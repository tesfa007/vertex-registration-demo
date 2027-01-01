// Reserved money and representatives of a member, in the profile, above the account list and in the payment forms.
// The database checks every step (ask_hold, review_hold, ask_hold_end, ask_representative, review_representative, end_representative, pay_by_representative). Load before member-profile.js is used and after dormant.js.
(function () {
  'use strict';
  const K = window.vxKit, line = document.getElementById('accDormant') || document.getElementById('accWaiting'); if (!K || !line) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const btn = (act, id, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-do="${act}" data-id="${esc(id)}">${text}</button>`;
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>`;
  const why = (title, label, save, run) => dialog(title, `<div class="as-form"><label class="full">${label}<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`, { save, onSave: async (_, f) => { await run(f.get('note')); } });
  const ST = { Pending: ['Waits for approval', 'wait'], Active: ['In use', 'ok'], Refused: ['Refused', 'bad'], Ended: ['Ended', ''] };
  const KINDS = ['Court order', 'Tax office', 'Asked by the member', 'Wrong payment', 'Dispute', 'Other'], may = r => [r.withdraw && 'Withdraw', r.transfer && 'Transfer'].filter(Boolean).join(', ');
  const fresh = async load => { window.vxRefreshBadges?.(); load(); note(); };

  K.extras = {
    holds: P => {
      const X = P.extra; if (!X) return ''; const open = P.accounts.filter(a => !['Closed', 'New', 'Pending'].includes(a.status));
      if (!X.holds.length && !(X.ask && open.length)) return '';
      return `<h4 style="margin:22px 0 8px;font-size:13px;color:var(--pri)">Reserved money</h4>${X.ask && open.length ? `<div class="as-row" style="margin-bottom:10px">${btn('hold', '', 'Reserve money')}</div>` : ''}` + grid(['Account', 'Why', 'Amount (ETB)', 'Status', ''], X.holds.map(h => `<tr><td><b>${esc(h.account)}</b><div class="as-sub">${esc(h.number)}</div></td><td>${esc(h.kind)}, ${esc(h.paper)}<div class="as-sub">${esc(h.reason)}</div></td><td class="ld-r"><b>${money(h.amount)}</b></td><td>${h.ending ? pill('Waits to be set free', 'wait') : h.status === 'Active' ? pill('Reserved', 'review') : pill(...ST[h.status])}<div class="as-sub">${h.status === 'Ended' ? day(h.ended_at) : h.until ? 'Until ' + day(h.until) : ''}</div></td>
        <td><div class="as-row">${h.can || h.mine ? btn('holdopen', h.id, h.can ? 'Decide' : 'Open', h.can ? 0 : 1) : ''}${h.can_end ? btn('holdend', h.id, 'Set free') : ''}</div></td></tr>`), 'No money is reserved.');
    },
    reps: P => {
      const X = P.extra; if (!X) return '<p class="as-empty">This could not be loaded. Open the profile again.</p>';
      return `<p class="as-sub" style="margin-bottom:12px">People the member trusts to use the accounts at the branch. The member signs an authority paper first.</p>${X.ask && P.status === 'verified' ? `<div class="as-row" style="margin-bottom:14px">${btn('rep', '', 'Add a representative', 0)}</div>` : ''}` + grid(['Person', 'May do', 'Per day (ETB)', 'Valid', 'Status', ''], X.reps.map(r => `<tr><td><b>${esc(r.name)}</b><div class="as-sub">${esc(r.relation)}, ${esc(r.phone)}</div></td><td>${may(r)}</td><td class="ld-r">${money(r.limit)}</td><td>${day(r.from)} to ${day(r.until)}</td><td>${pill(...ST[r.status])}${r.used ? `<div class="as-sub">${r.used} payment${r.used === 1 ? '' : 's'}</div>` : ''}</td><td>${btn('repopen', r.id, r.can ? 'Decide' : 'Open', r.can ? 0 : 1)}</td></tr>`), 'Nobody may act for this member.');
    },
    DO: {
      hold: (_, P, load) => {
        const open = P.accounts.filter(a => !['Closed', 'New', 'Pending'].includes(a.status));
        dialog('Reserve money', `<div class="as-form"><label>Account<select class="pay-input" name="account" required>${opts(open.map(a => [a.id, `${a.number}, ${a.category}${a.balance == null ? '' : ', ETB ' + money(a.balance)}`]), open.length === 1 ? open[0].id : P.mark, open.length === 1 ? undefined : 'Choose')}</select></label><label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" required></label><label>Why<select class="pay-input" name="kind" required>${opts(KINDS.map(k => [k, k]), '', 'Choose')}</select></label><label>Number of the letter or paper<input class="pay-input" name="paper" minlength="2" maxlength="80" required></label><label>Last day (optional)<input class="pay-input" name="until" type="date" min="${P.extra.today}"></label><label class="full">Reason<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea></label></div><p class="as-sub" style="margin-top:12px">The money is held at once. Another person confirms it. It can be more than the balance: then money that comes in is held too.</p>`, {
          save: 'Reserve', onSave: async (_, f) => { const r = await rpc('ask_hold', { p: Object.fromEntries(f) }); say(`${r.number}: the money is held and waits for confirmation`); await fresh(load); }
        });
      },
      holdopen: (id, P, load) => {
        const h = P.extra.holds.find(x => x.id === id), yes = h.ending ? 'Set free' : 'Confirm', d = dialog(h.ending ? 'Set the money free' : 'Reserved money', facts([['Account', `${h.account}, ${h.category}`], ['Amount', 'ETB ' + money(h.amount)], ['Why', h.kind], ['Paper', h.paper], h.until && ['Last day', day(h.until)], ['Asked by', `${h.by || ''}, ${when(h.at)}`], h.ending && ['Set free asked by', h.end_by || '']]) + `<p style="margin:12px 0">${esc(h.ending ? h.end_note : h.reason)}</p><div class="as-row">${h.can ? btn('y', '', yes, 0) + btn('n', '', h.ending ? 'Keep it reserved' : 'Refuse') : btn('n', '', 'Take back')}</div>`);
        d.addEventListener('click', async e => { const b = e.target.closest('[data-do]'); if (!b) return; if (b.dataset.do === 'y') { b.disabled = true; try { await rpc('review_hold', { p_id: id, p_yes: true }); d.close(); say('Saved'); await fresh(load); } catch (x) { b.disabled = false; say(x.message, true); } return; } d.close(); why(h.can ? 'Refuse' : 'Take back', 'Reason', 'Save', async n => { await rpc('review_hold', { p_id: id, p_yes: false, p_note: n }); say('Saved'); await fresh(load); }); });
      },
      holdend: (id, P, load) => why('Set the money free', 'Why is it free again? Another person must agree', 'Ask for approval', async n => { await rpc('ask_hold_end', { p_id: id, p_note: n }); say('Another person must agree now'); await fresh(load); }),
      rep: (_, P, load) => {
        if (!P.files.length) return say('Add the signed authority paper under Files first', true); const t = P.extra.today, next = new Date(Date.parse(t) + 365 * 864e5).toISOString().slice(0, 10);
        dialog('Add a representative', `<div class="as-form"><label>Full name<input class="pay-input" name="name" maxlength="100" required></label><label>Who this is for the member<input class="pay-input" name="relation" minlength="2" maxlength="60" required placeholder="Daughter"></label><label>Phone<input class="pay-input" name="phone" type="tel" required></label><label>ID type<select class="pay-input" name="id_type">${opts(['Fayda NID', 'Kebele ID', 'Passport', "Driver's licence", 'Other'].map(x => [x, x]))}</select></label><label>ID number<input class="pay-input" name="id_number" minlength="3" maxlength="60" required></label><label>Largest amount per day (ETB)<input class="pay-input" name="limit" type="number" min="0.01" step="0.01" required></label><label>First day<input class="pay-input" name="from" type="date" value="${t}" required></label><label>Last day<input class="pay-input" name="until" type="date" min="${t}" value="${next}" required></label><label class="full">Signed authority paper<select class="pay-input" name="file" required>${opts(P.files.map(f => [f.id, `${f.title} (${f.kind})`]), '', 'Choose')}</select></label></div>
          <label class="as-check" style="margin-top:12px"><input type="checkbox" name="withdraw" checked> <span>May withdraw money</span></label><label class="as-check" style="margin-top:6px"><input type="checkbox" name="transfer"> <span>May transfer money</span></label><p class="as-sub" style="margin-top:12px">Another person approves it. The member gets a message in the app.</p>`, {
          save: 'Send for approval', onSave: async (_, f) => { const v = Object.fromEntries(f), r = await rpc('ask_representative', { p: { ...v, member: P.id, withdraw: f.has('withdraw'), transfer: f.has('transfer') } }); say(`${r.number} waits for approval`); await fresh(load); }
        });
      },
      repopen: (id, P, load, url) => {
        const r = P.extra.reps.find(x => x.id === id), d = dialog(`${r.name}, ${r.number}`, facts([['Status', ST[r.status][0]], ['For the member', r.relation], ['Phone', r.phone], ['ID', `${r.id_type}, ${r.id_number}`], ['May do', may(r)], ['Per day', 'ETB ' + money(r.limit)], ['Valid', `${day(r.from)} to ${day(r.until)}`], ['Asked by', `${r.by || ''}, ${when(r.at)}`], r.reviewer && ['Decided by', r.reviewer]]) + (r.note ? `<p class="as-sub" style="margin-top:10px">${esc(r.note)}</p>` : '') + `<div class="as-row" style="margin-top:14px">${r.can ? btn('y', '', 'Approve', 0) + btn('n', '', 'Refuse') : r.mine ? btn('n', '', 'Take back') : ''}${r.can_end ? btn('e', '', 'End it') : ''}${url[r.path] ? `<a class="as-btn alt sm" href="${esc(url[r.path])}" target="_blank" rel="noopener">Authority paper</a>` : ''}</div>`);
        d.addEventListener('click', async e => {
          const b = e.target.closest('[data-do]'); if (!b) return; const k = b.dataset.do;
          if (k === 'y') { b.disabled = true; try { await rpc('review_representative', { p_id: id, p_yes: true }); d.close(); say('Approved'); await fresh(load); } catch (x) { b.disabled = false; say(x.message, true); } return; }
          d.close(); why(k === 'e' ? 'End it' : r.can ? 'Refuse' : 'Take back', 'Reason', 'Save', async n => { await (k === 'e' ? rpc('end_representative', { p_id: id, p_note: n }) : rpc('review_representative', { p_id: id, p_yes: false, p_note: n })); say('Saved'); await fresh(load); });
        });
      }
    }
  };

  /* ---------- one line above the account list ---------- */
  const box = document.createElement('div'); box.className = 'ld-waiting'; box.id = 'accExtras'; box.setAttribute('role', 'status'); box.hidden = true; line.after(box);
  async function note() {
    let l; try { l = await rpc('member_requests_waiting'); } catch (_) { box.hidden = true; return; }
    box.hidden = !l.length; if (!l.length) return; const h = l.filter(x => x.kind === 'hold').length, j = l.filter(x => x.kind === 'joint').length, r = l.length - h - j;
    box.innerHTML = `<span>Waiting for approval: ${[h && `<b>${h}</b> reserved money`, r && `<b>${r}</b> representative${r === 1 ? '' : 's'}`, j && `<b>${j}</b> joint account${j === 1 ? '' : 's'}`].filter(Boolean).join(', ')}.</span><button type="button" class="as-btn sm">Show</button>`;
    box.querySelector('button').onclick = () => {
      const d = dialog('Waiting for approval', grid(['Member', 'What', ''], l.map((x, i) => `<tr><td><b>${esc(x.member)}</b></td><td>${esc(x.task)}<div class="as-sub">${esc(x.what)}<br>${esc(x.by || '')}, ${esc(when(x.at))}</div></td><td><button type="button" class="as-btn${x.can ? '' : ' alt'} sm" data-i="${i}">${x.can ? 'Decide' : 'Open'}</button></td></tr>`), '')); d.classList.add('ms-dialog');
      d.addEventListener('click', e => { const b = e.target.closest('[data-i]'); if (!b) return; const x = l[b.dataset.i]; d.close(); window.vxMemberProfile(x.member_id, { tab: x.kind === 'rep' ? 'reps' : 'accounts' }); });
    };
  }
  const open = window.openAccountsModule; if (open) window.openAccountsModule = function () { const r = open.apply(this, arguments); note(); return r; };

  /* ---------- who stands at the counter, in the payment forms ---------- */
  // Shown only when the member has a representative for this kind of payment.
  const people = {};
  K.counter = {
    async draw(id, kind, member, after) {
      let el = document.querySelector(`[data-counter="${id}"]`); if (!el) { el = document.createElement('div'); el.dataset.counter = id; el.className = 'pay-field'; el.style.marginBottom = '12px'; }
      after.after(el); if (people[id]?.member === member) return; people[id] = { member, list: [] }; el.hidden = true; el.innerHTML = '';
      if (!member) return; let l; try { l = (await rpc('representatives_now', { p_member: member })).filter(r => r[kind]); } catch (_) { return; }
      if (people[id].member !== member) return; people[id].list = l; if (!l.length) return;
      el.innerHTML = `<label for="ct-${id}">Who is at the counter</label><select class="pay-input" id="ct-${id}">${opts([['', 'The member'], ...l.map(r => [r.id, `${r.name}, ${r.relation}`])], '')}</select><div data-more hidden style="margin-top:8px"></div>`; el.hidden = false;
      el.querySelector('select').onchange = e => { const r = l.find(x => x.id === e.target.value), m = el.querySelector('[data-more]'); m.hidden = !r; m.innerHTML = r ? `<p class="as-sub">${esc(r.id_type)}: <b>${esc(r.id_number)}</b>. Up to ETB ${money(r.left)} more today.</p><label class="as-check" style="text-transform:none;letter-spacing:0"><input type="checkbox" data-ok> <span>I checked this ID and the person</span></label>` : ''; };
    },
    hide(id) { const el = document.querySelector(`[data-counter="${id}"]`); if (el) el.hidden = true; delete people[id]; },
    // null: the member. A text: what is missing. Otherwise the representative.
    who(id) { const el = document.querySelector(`[data-counter="${id}"]`), v = el && !el.hidden && el.querySelector('select')?.value, r = v && people[id]?.list.find(x => x.id === v); return !r ? null : el.querySelector('[data-ok]').checked ? r : 'Check the ID of the representative first'; },
    clear(id) { delete people[id]; }
  };
})();
