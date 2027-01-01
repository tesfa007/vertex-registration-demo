// Joint accounts: one account that belongs to several members. In the profile under Accounts, and in the payment forms where the holders sign.
// The database checks every step (ask_joint, review_joint, joint_page, joint_now, pay_joint). Load after member-extras.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.extras || !K.counter) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K, RULE = { any: 'Each holder can sign alone', all: 'All holders must sign together' };
  const btn = (act, id, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-do="${act}" data-id="${esc(id)}">${text}</button>`;
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>`, ST = { Pending: ['Waits for approval', 'wait'], Approved: ['Approved', 'ok'], Refused: ['Refused', 'bad'] };
  const grid = (cols, rows) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>`, files = P => `<label class="full">Paper signed by all holders<select class="pay-input" name="file" required>${opts(P.files.map(f => [f.id, `${f.title} (${f.kind})`]), '', 'Choose')}</select></label><label class="full">Reason<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea></label>`;
  const send = (load, p) => rpc('ask_joint', { p }).then(r => { say(`${r.number} waits for approval`); window.vxRefreshBadges?.(); load(); });

  K.jointPart = P => {
    const J = P.joint; if (!J) return ''; const open = J.requests.filter(r => r.status === 'Pending'), free = P.accounts.filter(a => a.status === 'Verified' && a.category !== 'Kids Saving'); if (!J.mine.length && !J.others.length && !J.requests.length && !(J.ask && free.length)) return '';
    const busy = a => open.some(r => r.account === a), mine = J.mine.map(a => `<tr><td><b>${esc(a.account)}</b><div class="as-sub">${esc(a.category)}</div></td><td>${a.people.map(p => `${esc(p.name)}${p.ok ? '' : ' ' + pill('Cannot sign', 'bad')}`).join('<br>')}</td><td>${RULE[a.rule]}</td><td><div class="as-row">${J.ask && !busy(a.account) ? btn('joint', a.account_id, 'Change holders') + btn('jointend', a.account_id, 'End') : ''}</div></td></tr>`);
    const other = J.others.map(a => `<tr><td><b>${esc(a.account)}</b><div class="as-sub">${esc(a.category)}</div></td><td>With ${esc(a.owner)}</td><td>${RULE[a.rule]}</td><td></td></tr>`);
    return `<h4 style="margin:22px 0 8px;font-size:13px;color:var(--pri)">Joint accounts</h4>${J.ask && free.some(a => !J.mine.some(m => m.account === a.number) && !busy(a.number)) ? `<div class="as-row" style="margin-bottom:10px">${btn('joint', '', 'Make an account joint')}</div>` : ''}` + (mine.length + other.length ? grid(['Account', 'Holders', 'Who signs', ''], [...mine, ...other]) : '<p class="as-empty">No joint account.</p>')
      + (J.requests.length ? grid(['Request', 'What', 'Status', ''], J.requests.slice(0, 5).map(r => `<tr><td><b>${esc(r.number)}</b><div class="as-sub">${esc(r.by || '')}, ${esc(when(r.at))}</div></td><td>${r.ends ? 'End' : 'Joint account'}, ${esc(r.account)}</td><td>${pill(...ST[r.status])}</td><td>${btn('jointopen', r.id, r.can ? 'Decide' : 'Open', r.can ? 0 : 1)}</td></tr>`)) : '');
  };
  Object.assign(K.extras.DO, {
    joint: (id, P, load) => {
      if (!P.files.length) return say('Add the paper that all holders signed under Files first', true);
      const now = P.joint.mine.find(a => a.account_id === id), had = now ? now.people.filter(p => !p.first) : [], free = P.accounts.filter(a => a.status === 'Verified' && a.category !== 'Kids Saving' && !P.joint.mine.some(m => m.account === a.number));
      dialog(now ? `Holders of ${now.account}` : 'Make an account joint', `<div class="as-form">${now ? '' : `<label>Account<select class="pay-input" name="account" required>${opts(free.map(a => [a.id, `${a.number}, ${a.category}`]), free.length === 1 ? free[0].id : P.mark, free.length === 1 ? undefined : 'Choose')}</select></label>`}<label>Who signs for money out<select class="pay-input" name="rule" required>${opts([['any', RULE.any], ['all', RULE.all]], now?.rule || 'all')}</select></label>
        ${[0, 1, 2].map(i => `<label>${i ? 'Another holder (optional)' : 'Member number of the other holder'}<input class="pay-input" name="m${i}" autocomplete="off" ${i ? '' : 'required'} value="${esc(had[i]?.number || '')}"></label>`).join('')}${files(P)}</div><p class="as-sub" style="margin-top:12px">${esc(P.name)} stays a holder. Every holder is a member with a checked ID. Another person approves it, and all holders get a message.</p>`, {
        save: 'Send for approval', onSave: async (_, f) => send(load, { account: now ? id : f.get('account'), rule: f.get('rule'), members: [0, 1, 2].map(i => f.get('m' + i).trim()).filter(Boolean), file: f.get('file'), reason: f.get('reason') })
      });
    },
    jointend: (id, P, load) => {
      if (!P.files.length) return say('Add the paper that all holders signed under Files first', true); const a = P.joint.mine.find(x => x.account_id === id);
      dialog(`End the joint account ${a.account}`, `<p class="as-sub">The account then belongs to ${esc(P.name)} alone. Another person approves it.</p><div class="as-form" style="margin-top:12px">${files(P)}</div>`, { save: 'Send for approval', onSave: async (_, f) => send(load, { account: id, ends: true, file: f.get('file'), reason: f.get('reason') }) });
    },
    jointopen: (id, P, load, url) => {
      const r = P.joint.requests.find(x => x.id === id), over = () => { window.vxRefreshBadges?.(); load(); };
      const d = dialog(`${r.ends ? 'End the joint account' : 'Joint account'}, ${r.number}`, facts([['Status', ST[r.status][0]], ['Account', r.account], ['Member', P.name], !r.ends && ['Other holders', r.holders.join('; ')], !r.ends && ['Who signs', RULE[r.rule]], ['Asked by', `${r.by || ''}, ${when(r.at)}`], r.reviewer && ['Decided by', r.reviewer]]) + `<p style="margin:12px 0">${esc(r.reason)}</p>${r.note ? `<p class="as-sub" style="margin-bottom:12px">${esc(r.note)}</p>` : ''}<div class="as-row">${r.can ? btn('y', '', 'Approve', 0) + btn('n', '', 'Refuse') : r.own ? btn('n', '', 'Take back') : ''}${url[r.path] ? `<a class="as-btn alt sm" href="${esc(url[r.path])}" target="_blank" rel="noopener">Signed paper</a>` : ''}</div>`);
      d.addEventListener('click', async e => {
        const b = e.target.closest('[data-do]'); if (!b) return;
        if (b.dataset.do === 'y') { b.disabled = true; try { await rpc('review_joint', { p_id: id, p_yes: true }); d.close(); say('Approved'); over(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
        d.close(); dialog(r.can ? 'Refuse' : 'Take back', '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save: 'Save', onSave: async (_, f) => { await rpc('review_joint', { p_id: id, p_yes: false, p_note: f.get('note') }); say('Saved'); over(); } });
      });
    }
  });

  /* ---------- who signs, in the payment forms ---------- */
  // A joint account asks for its holders. A representative of one member cannot sign for it.
  const css = document.createElement('style'); css.textContent = '[data-counter].jt-off{display:none!important}[data-joint] .as-check{text-transform:none;letter-spacing:0;font-size:13px}'; document.head.appendChild(css);
  const normal = K.counter, at = {}, el = id => document.querySelector(`[data-joint="${id}"]`);
  const rep = (id, off) => document.querySelector(`[data-counter="${id}"]`)?.classList.toggle('jt-off', off);
  K.counter = {
    async draw(id, kind, member, after, acc) {
      normal.draw(id, kind, member, after);
      if (!acc) { el(id)?.remove(); delete at[id]; return rep(id, false); }
      if (at[id]?.acc === acc) return; el(id)?.remove(); const s = at[id] = { acc, wait: true }; let j = null;
      try { j = await rpc('joint_now', { p_account: acc }); } catch (_) { /* the database asks for the signatures again when the payment is sent */ }
      if (at[id] !== s) return; s.wait = false; s.j = j; rep(id, !!j); if (!j) return;
      const box = document.createElement('fieldset'); box.dataset.joint = id; box.className = 'vx-accs'; after.after(box);
      box.innerHTML = `<legend>Joint account: who signs *</legend><p style="color:var(--mut);margin-bottom:6px">${RULE[j.rule]}.</p>${j.people.map(p => `<label class="as-check"><input type="checkbox" data-who="${esc(p.id)}" ${p.ok ? '' : 'disabled'}> <span><b>${esc(p.name)}</b>${p.ok ? '' : ' (cannot sign any more)'}<small>${esc([p.number, p.id_number && `ID ${p.id_number}`].filter(Boolean).join(', '))}</small></span></label>`).join('')}<label class="as-check" style="margin-top:6px"><input type="checkbox" data-ok> <span>I checked the ID and the signature of everybody who signs</span></label>`;
    },
    hide(id) { normal.hide(id); el(id)?.remove(); delete at[id]; },
    // For a joint account: a text says what is missing, otherwise the people who sign.
    who(id) {
      const s = at[id]; if (!s || (!s.wait && !s.j)) return normal.who(id); if (s.wait) return 'The account is still loading. Try again in a moment.';
      const ids = [...el(id).querySelectorAll('[data-who]:checked')].map(x => x.dataset.who), names = s.j.people.filter(p => ids.includes(p.id)).map(p => p.name);
      if (!ids.length) return 'Choose who signs for this joint account'; if (s.j.rule === 'all' && ids.length < s.j.people.length) return 'All holders of this account must sign';
      return el(id).querySelector('[data-ok]').checked ? { joint: ids, name: names.join(' and ') } : 'Check the ID of everybody who signs first';
    },
    clear(id) { normal.clear(id); el(id)?.remove(); delete at[id]; }
  };
})();
