// Loan Portfolio > Groups: members who borrow together and stand in for each other. One application gives every member a loan of their own.
// The database checks every step (group_list, group_page, group_join, group_leave, group_lead, group_apply). Load after collection-list.js and live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, dialog, pill, opts } = K, st = { branch: '', group: null };
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '', n = (x, w) => `${x} ${w}${Number(x) === 1 ? '' : 's'}`;
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); }, btn = (act, id, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-g="${act}" data-id="${esc(id || '')}">${text}</button>`;
  const wrap = (head, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head.map(h => `<th${/ETB/.test(h) ? ' class="ld-r"' : ''}>${h}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const LOAN = { Active: 'ok', Pending: 'wait', Approved: 'wait', Closed: '', Rejected: 'bad', 'Written off': 'bad' };

  function join(G) {
    dialog(`Add a member to ${G.name}`, `<div class="as-form"><label>Member number<input class="pay-input" name="member" required autocomplete="off"></label><label>Number of the signed group paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required><small>The member signs to stand in for the others</small></label></div><label class="as-check" style="margin-top:12px"><input type="checkbox" name="leader"${G.members.some(m => m.leader) ? '' : ' checked'}> <span>Leader of the group</span></label>`, {
      save: 'Add member', onSave: async (_, f) => { await rpc('group_join', { p_group: G.id, p_member: f.get('member'), p_leader: f.has('leader'), p_paper: f.get('paper') }); say('Member added'); again(); }
    });
  }
  function apply(G, R) {
    const busy = new Set(G.loans.filter(l => ['Pending', 'Approved', 'Active'].includes(l.status)).map(l => l.member_id)), free = G.members.filter(m => !busy.has(m.id) && m.accounts.length);
    if (!free.length) return say('Every member still has a loan of this group, or has no open account', true);
    const d = dialog(`New group loan, ${G.name}`, `<div class="as-form"><label>Loan product<select class="pay-input" name="product" required>${opts(G.products.map(p => [p.name, p.name]), '', 'Choose')}</select></label><label>Months<input class="pay-input" name="months" type="number" min="1" max="360" required></label><label data-rate hidden>Agreed interest per year (%)<input class="pay-input" name="rate" type="number" min="0" max="99" step="0.01"></label><label>Sector<select class="pay-input" name="sector" required>${opts(R.sectors.map(s => [s, s]), '', 'Choose')}</select></label><label class="full">What the money is used for<input class="pay-input" name="purpose" minlength="3" maxlength="200" required></label></div>
      <h4 style="margin:18px 0 8px;font-size:13px;color:var(--pri)">Amount for each member <span class="as-sub" data-sum></span></h4>${wrap(['Member', 'Into account', 'Amount (ETB)'], free.map(m => `<tr><td><b>${esc(m.name)}</b><div class="as-sub">${esc(m.number)}</div></td><td><select class="pay-input" data-acc aria-label="Account of ${esc(m.name)}">${opts(m.accounts.map(a => [a.id, `${a.number}, ${a.category}`]), m.accounts.length === 1 ? m.accounts[0].id : '', m.accounts.length === 1 ? undefined : 'Choose')}</select></td><td class="ld-r"><input class="pay-input" data-amt type="number" min="0.01" step="0.01" style="min-width:110px" aria-label="Amount for ${esc(m.name)}"></td></tr>`), '')}
      <p class="as-sub" style="margin-top:12px">Empty means no loan for this member. Each loan goes the normal way: credit committee, General Manager, Finance. Either all applications are entered or none.</p>`, {
      save: 'Send to the committee', onSave: async (f, v) => {
        const rows = [...f.querySelectorAll('[data-amt]')].filter(i => i.value).map(i => ({ amount: i.value, account: i.closest('tr').querySelector('[data-acc]').value, who: i.closest('tr').querySelector('b').textContent })), miss = rows.find(r => !r.account); if (miss) throw new Error(`Choose the account of ${miss.who}`);
        const r = await rpc('group_apply', { p: { group: G.id, product: v.get('product'), months: v.get('months'), rate: v.get('rate') || '', sector: v.get('sector'), purpose: v.get('purpose'), rows } }); again(); const notes = r.loans.flatMap(l => (l.notes || []).filter(x => x !== 'No guarantee is linked').map(x => `${l.member}: ${x}`));
        K.finished('Group loan sent to the committee', [`${n(r.loans.length, 'loan')} for ${esc(G.name)}, together ETB ${money(r.sum)}.`, ...notes.map(x => esc(x) + '.')]);
      }
    }); d.classList.add('ms-dialog');
    const f = d.querySelector('form').elements; f.product.onchange = () => { const p = G.products.find(x => x.name === f.product.value); d.querySelector('[data-rate]').hidden = !p?.agreed; f.rate.required = !!p?.agreed; f.rate.value = p?.agreed ? p.rate : ''; };
    d.addEventListener('input', () => { const s = [...d.querySelectorAll('[data-amt]')].reduce((a, i) => a + Number(i.value || 0), 0); d.querySelector('[data-sum]').textContent = s ? 'Together ETB ' + money(s) : ''; });
  }
  const sheet = G => K.printSheet(`Group meeting, ${G.name}`, `Date: ____________________  Place: ____________________  ${n(G.members.length, 'member')}`, ['No.', 'Member', 'Phone', 'Loan payment due (ETB)', 'Loan paid (ETB)', 'Savings paid (ETB)', 'Signature'], G.members.map((m, i) => [i + 1, m.name + (m.leader ? ' (leader)' : ''), m.phone || '', money(G.loans.filter(l => l.member_id === m.id).reduce((s, l) => s + Number(l.due), 0)), '', '', '']), ['', 'Total', '', money(G.loans.reduce((s, l) => s + Number(l.due), 0)), '', '', '']);

  async function one(box, R) {
    const G = await rpc('group_page', { p_id: st.group }), open = G.loans.filter(l => l.status === 'Active'), sum = (l, k) => l.reduce((s, x) => s + Number(x[k] || 0), 0), few = G.members.length < R.rules.min, locked = G.loans.some(l => ['Pending', 'Approved', 'Active', 'Written off'].includes(l.status));
    const stop = !G.active ? 'This group is switched off.' : few ? `A group needs at least ${R.rules.min} members for a loan.` : !G.members.some(m => m.leader) ? 'Choose the leader of the group first.' : G.late.length && R.rules.late === 'stop' ? `No new loan while a member is late: ${G.late.join(', ')}.` : '';
    box.innerHTML = `<div class="as-row" style="margin-bottom:12px">${btn('back', '', 'Back to all groups')}</div>` + K.tiles([['Members', String(G.members.length), G.max ? `Up to ${G.max}` : 'No limit set'], ['Still owed', 'ETB ' + money(sum(open, 'owed')), n(open.length, 'running loan')], ['To pay now', 'ETB ' + money(sum(open, 'due')), 'With interest and penalty'], ['Late', String(G.late.length), G.late.length ? G.late.join(', ') : 'Nobody']])
      + K.card(G.name, `${G.code}. The members stand in for the loans of each other.`, (G.edit && stop ? `<p class="ld-note">${esc(stop)}</p>` : '') + wrap(['Member', 'Phone', 'Signed paper', 'Loans', ''], G.members.map(m => `<tr><td><b>${esc(m.name)}</b> ${m.leader ? pill('Leader', 'ok') : ''}<div class="as-sub">${esc(m.number)}, since ${day(m.since)}</div></td><td>${esc(m.phone || '')}</td><td>${esc(m.paper)}</td><td>${m.late ? pill(`${m.late} days late`, 'bad') : ''}</td><td><div class="as-row">${btn('profile', m.id, 'Profile')}${G.edit && !m.leader ? btn('lead', m.id, 'Make leader') : ''}${G.edit && !locked ? btn('leave', m.id, 'Take out') : ''}</div></td></tr>`), 'No member yet.'),
        `<div class="as-row">${G.edit && G.active ? btn('join', '', 'Add member') + (stop ? '' : btn('apply', '', 'New group loan', 0)) : ''}${G.members.length ? btn('sheet', '', 'Meeting sheet') : ''}</div>`)
      + K.card('Loans of the group', locked ? 'Nobody can leave the group while it has open loans.' : '', wrap(['Loan', 'Member', 'Amount (ETB)', 'Still owed (ETB)', 'To pay now (ETB)', 'Status'], G.loans.map(l => `<tr><td><b>${esc(l.number)}</b><div class="as-sub">${esc(l.product)}, ${day(l.at)}</div></td><td>${esc(l.member)}</td><td class="ld-r">${money(l.amount)}</td><td class="ld-r"><b>${money(l.owed)}</b></td><td class="ld-r">${money(l.due)}</td><td>${pill(l.status, LOAN[l.status])}${l.late ? `<div class="as-sub">${l.late} days late</div>` : ''}</td></tr>`), 'No loan yet.'));
    box.onclick = async e => {
      const b = e.target.closest('[data-g]'); if (!b) return; const k = b.dataset.g, m = G.members.find(x => x.id === b.dataset.id);
      if (k === 'back') { st.group = null; again(); } else if (k === 'join') join(G); else if (k === 'apply') apply(G, R); else if (k === 'sheet') sheet(G); else if (k === 'profile') window.vxMemberProfile(m.id, { tab: 'loans' });
      else if (k === 'lead') { b.disabled = true; try { await rpc('group_lead', { p_group: G.id, p_member: m.id }); say(`${m.name} leads the group now`); again(); } catch (x) { b.disabled = false; say(x.message, true); } }
      else if (k === 'leave') dialog(`Take ${m.name} out of the group`, '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save: 'Take out', onSave: async (_, f) => { await rpc('group_leave', { p_group: G.id, p_member: m.id, p_note: f.get('note') }); say('Saved'); again(); } });
    };
  }
  // list: the register of the groups, where a group gets its name and its size.
  K.loanGroups = async (box, list) => {
    const top = document.createElement('div'), below = document.createElement('div'); box.append(top, below);
    let R; try { R = await rpc('group_list', { p_branch: st.branch || null }); } catch (e) { if (!/access/.test(e.message)) throw e; return list(below); }
    if (st.group) { try { return await one(top, R); } catch (e) { st.group = null; say(e.message, true); } }
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], on = R.rows.filter(r => r.status === 'Active' || r.loans);
    top.innerHTML = K.card('Groups that borrow together', `The members stand in for each other. ${R.rules.late === 'stop' ? 'While one member is late, no other loan of the group goes on.' : 'Late members are shown.'} A group needs at least ${R.rules.min} members for a loan.`, (branches?.length ? `<div class="as-tools"><label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label></div>` : '')
      + wrap(['Group', 'Members', 'Running loans', 'Still owed (ETB)', 'Late', ''], on.map(r => `<tr><td><b>${esc(r.name)}</b><div class="as-sub">${esc(r.code)}, ${esc(r.branch)}${r.leader ? `, led by ${esc(r.leader)}` : ''}</div></td><td>${r.members}${r.max ? ` of ${r.max}` : ''}</td><td>${r.loans}${r.waiting ? `<div class="as-sub">${r.waiting} waiting</div>` : ''}</td><td class="ld-r"><b>${money(r.owed)}</b></td><td>${r.late ? pill(n(r.late, 'member'), 'bad') : pill('Nobody', 'ok')}</td><td>${btn('open', r.id, 'Open', r.edit ? 0 : 1)}</td></tr>`), 'No group yet. Add one below, then open it here to add the members.'));
    top.onclick = e => { const b = e.target.closest('[data-g=open]'); if (b) { st.group = b.dataset.id; again(); } };
    top.onchange = e => { if (e.target.name === 'branch') { st.branch = e.target.value; again(); } };
    await list(below);
  };

  K.groupRules = (el, o) => {
    const r = o.group_rules; if (!r) return; const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Group loans</h2><div class="as-form"><label>Smallest group for a loan<input class="pay-input" name="min" type="number" min="2" max="30" required value="${esc(r.min)}"></label><label>When a member is late<select class="pay-input" name="late">${opts([['stop', 'Stop the other loans of the group'], ['show', 'Only show it']], r.late)}</select><small>Loans that are already paid out go on as normal</small></label></div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; try { await rpc('save_group_rules', { p: Object.fromEntries(new FormData(box)) }); K.applyOrg(await rpc('org_profile')); say('Rules for group loans saved'); } catch (x) { err.textContent = x.message; err.hidden = false; } b.disabled = false; };
  };
})();
