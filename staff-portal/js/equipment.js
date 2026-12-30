// Finance > Asset Management: what the equipment of every branch is worth, and its yearly loss of value.
// Equipment is bought through Running Costs. After the year ends Finance prepares the loss, the General Manager approves it, and then it is a cost in the ledger.
// The database counts and checks everything (equipment_page, prepare_equipment_loss, review_equipment_loss, save_equipment_rules). Load after costs.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('finPaneAssets')) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const num = v => Number(v || 0).toLocaleString('en-US'), money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v), sum = (l, f) => l.reduce((s, x) => s + Number(f(x)), 0);
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' });
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const status = s => s === 'Pending' ? pill('Waits for approval', 'wait') : s === 'Rejected' ? pill('Refused', 'bad') : pill('Approved', 'ok');
  const lines = items => `<div class="as-table-wrap" style="margin-top:14px"><table class="dash-table"><thead><tr><th>Asset</th><th class="ld-r">Months</th><th class="ld-r">Rate</th><th class="ld-r">Value before (ETB)</th><th class="ld-r">Loss (ETB)</th><th class="ld-r">Value after (ETB)</th></tr></thead><tbody>${items.map(i => `<tr><td><b>${esc(i.name)}</b><div class="as-sub">${esc(i.code)}${i.off ? ', not used any more' : ''}${i.take ? ', new in the books' : ''}</div></td><td class="ld-r">${i.off ? '' : num(i.months)}</td><td class="ld-r">${i.off ? '' : num(i.rate) + '%'}</td><td class="ld-r">${money(i.before)}</td><td class="ld-r">${money(i.loss)}</td><td class="ld-r">${money(i.after)}</td></tr>`).join('')}</tbody></table></div>`;
  const taken = v => Number(v) ? `<p class="as-sub" style="margin-top:12px">${etb(v)} of equipment owned before comes into the books with this entry. That part is not a cost.</p>` : '';

  function prepare(d, b) {
    dialog(`Loss of value, ${b.name}`, facts([['Year', esc(d.year)], ['Booked on', day(d.year_end)], ['Loss of value', `<b>${etb(b.last.amount)}</b>`]]) + lines(b.items) + taken(b.last.taken_in) + '<p class="as-sub" style="margin-top:12px">The General Manager of the branch approves it. After that it lowers the profit of that year. No money leaves Vertex.</p>', {
      save: 'Send for approval', onSave: async () => { await rpc('prepare_equipment_loss', { p_branch: b.id }); say('Sent for approval'); again(); }
    });
  }
  function open(e) {
    const yes = e.status === 'Pending' && e.can && !e.blocked, no = e.status === 'Pending' && (e.can || e.mine);
    const w = dialog(`Loss of value, ${e.number}`, facts([['Branch', esc(e.branch)], ['Year', esc(e.year)], ['Booked on', day(e.day)], ['Loss of value', `<b>${etb(e.amount)}</b>`], ['Status', status(e.status)], ['Prepared by', `${esc(e.by || 'Not recorded')}, ${esc(when(e.at))}`], e.reviewed_at && [e.status === 'Rejected' ? 'Refused by' : 'Approved by', `${esc(e.reviewer || 'Not recorded')}, ${esc(when(e.reviewed_at))}`]])
      + lines(e.items) + taken(e.taken_in) + (e.note ? `<p class="as-sub">${esc(e.note)}</p>` : '') + (e.status === 'Pending' && !yes ? `<p class="as-sub" style="margin-top:12px">${e.can ? 'You prepared this, so another person must approve it.' : 'The General Manager of the branch decides.'}</p>` : '')
      + (yes || no ? `<div class="as-row" style="margin-top:14px">${yes ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button>' : ''}${no ? `<button type="button" class="as-btn alt sm" data-do="no">${e.mine ? 'Take back' : 'Refuse'}</button>` : ''}</div>` : ''));
    w.addEventListener('click', async ev => {
      const b = ev.target.closest('[data-do]'); if (!b) return;
      if (b.dataset.do === 'yes') { b.disabled = true; try { await rpc('review_equipment_loss', { p_id: e.id, p_yes: true }); w.close(); say('Loss of value approved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      w.close();
      dialog(e.mine ? 'Take back' : 'Refuse the loss of value', '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save: e.mine ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('review_equipment_loss', { p_id: e.id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    });
  }
  // register draws the plain list with its edit forms. Super Admins use these forms from the list here, so it stays hidden.
  K.equipment = async (box, register) => {
    const d = await rpc('equipment_page'), many = d.branches.length > 1, forms = document.createElement('div'), next = sum(d.branches, b => b.next.amount);
    const edit = d.can_edit ? register(forms) : null; forms.hidden = true;
    const row = i => `<tr><td><b>${esc(i.name)}</b><div class="as-sub">${esc(i.code)}${many ? `, ${esc(i.branch)}` : ''}</div></td><td>${day(i.from)}</td><td class="ld-r">${i.rate ? `${num(i.rate)}%` : 'Not set'}<div class="as-sub">${esc(i.method || 'Straight line')}</div></td><td class="ld-r">${money(i.price)}</td><td class="ld-r">${money(i.lost)}</td><td class="ld-r"><b>${money(i.worth)}</b></td><td>${i.active ? pill('In use', 'ok') : pill('Not used', '')}</td>${d.can_edit ? `<td><div class="as-row"><button type="button" class="as-btn alt sm" data-form="${i.id}">Edit</button><button type="button" class="as-btn alt sm" data-off="${i.id}">${i.active ? 'Not used any more' : 'Use again'}</button></div></td>` : ''}</tr>`;
    const list = K.card('Equipment', 'Buy new equipment under Running Costs, with the kind of cost Equipment bought. After the approval it is in this list.',
      d.items.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Asset</th><th>Loses value from</th><th class="ld-r">Rate a year</th><th class="ld-r">Price (ETB)</th><th class="ld-r">Lost so far (ETB)</th><th class="ld-r">Value now (ETB)</th><th>Status</th>${d.can_edit ? '<th></th>' : ''}</tr></thead><tbody>${d.items.map(row).join('')}</tbody></table></div>` : '<p class="as-empty">No equipment yet.</p>',
      `<div class="as-row">${d.items.length ? '<button type="button" class="as-btn alt" data-export>Export</button>' : ''}${d.can_edit ? '<button type="button" class="as-btn" data-form="">Add equipment owned before</button>' : ''}</div>`);
    const state = b => b.state === 'Pending' ? pill('Waits for approval', 'wait') : b.state === 'Completed' ? pill('Done', 'ok') : !Number(b.last.amount) ? '<span class="as-sub">Nothing to count</span>' : b.why ? `<span class="as-sub">${esc(b.why)}</span>` : d.can_prepare ? `<button type="button" class="as-btn alt sm" data-put="${b.id}">Count the loss</button>` : pill('Not counted yet', 'wait');
    const year = d.on ? K.card(`Loss of value, ${esc(d.year)}`, `Counted once for the finished year, on ${day(d.year_end)}. It lowers the profit of that year.`,
      `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Branch</th><th class="ld-r">Finished year (ETB)</th><th></th><th class="ld-r">Running year, expected (ETB)</th></tr></thead><tbody>${d.branches.map(b => `<tr><td><b>${esc(b.name)}</b></td><td class="ld-r">${b.state === 'Completed' ? money(d.entries.find(e => e.branch === b.name && e.day === d.year_end && e.status === 'Completed')?.amount) : money(b.last.amount)}</td><td>${state(b)}</td><td class="ld-r">${money(b.next.amount)}</td></tr>`).join('')}</tbody></table></div>`) : '';
    const log = d.entries.length ? K.card('Losses of value counted', '', `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Year</th><th>Number</th><th>Branch</th><th class="ld-r">Loss (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${d.entries.map(e => { const act = e.status === 'Pending' && e.can && !e.blocked; return `<tr><td>${esc(e.year)}</td><td>${esc(e.number)}</td><td>${esc(e.branch)}</td><td class="ld-r">${money(e.amount)}</td><td>${status(e.status)}</td><td><button type="button" class="as-btn${act ? '' : ' alt'} sm" data-entry="${e.id}">${act ? 'Decide' : 'Open'}</button></td></tr>`; }).join('')}</tbody></table></div>`) : '';
    const mine = d.entries.some(e => e.status === 'Pending' && e.can && !e.blocked), on = d.items.filter(i => i.active);
    box.innerHTML = K.tiles([['Equipment in use', num(on.length), `Bought for ${etb(sum(on, i => i.price))}`], ['Value now', etb(sum(d.items, i => i.worth)), `${etb(sum(d.items, i => i.lost))} lost so far`], ...(d.on ? [['Expected loss this year', etb(next), `Up to ${day(d.now_end)}`]] : [])]) + (mine ? log : '') + list + year + (mine ? '' : log);
    box.append(forms);
    box.onclick = async e => {
      const f = e.target.closest('[data-form]'), o = e.target.closest('[data-off]'), p = e.target.closest('[data-put]'), x = e.target.closest('[data-entry]');
      if (e.target.closest('[data-export]')) K.download('equipment', ['Code', 'Name', 'Branch', 'Loses value from', 'Rate a year (%)', 'Method', 'Price (ETB)', 'Lost so far (ETB)', 'Value now (ETB)', 'Status'], d.items.map(i => [i.code, i.name, i.branch, i.from, i.rate || '', i.method || 'Straight line', i.price, i.lost, i.worth, i.active ? 'In use' : 'Not used']));
      if (p) prepare(d, d.branches.find(b => b.id === p.dataset.put));
      if (x) open(d.entries.find(v => v.id === x.dataset.entry));
      if (f) { await edit; forms.querySelector(`[data-edit="${f.dataset.form}"]`)?.click(); }
      if (o) {
        const i = d.items.find(v => v.id === o.dataset.off); await edit;
        if (i.active && !await K.sure('Not used any more', { list: [['Asset', i.name], ['Value now', etb(i.worth)]], text: 'It was sold, broken or given away. What is left of its value is counted as lost when the year ends.', yes: 'Not used any more' })) return;
        forms.querySelector(`[data-flip="${i.id}"]`)?.click();
      }
    };
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.equipmentRules = (el, o) => {
    const r = o.equipment_rules; if (!r) return;
    const box = document.createElement('form'), pick = (name, label, val, a, b, hint) => `<label>${label}<select class="pay-input" name="${name}"><option value="yes">${a}</option><option value="no" ${val === false ? 'selected' : ''}>${b}</option></select><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Equipment</h2><div class="as-form">${pick('eq_on', 'Count the yearly loss of value', r.on, 'Yes', 'No', 'It lowers the profit of the year.')}${pick('eq_month', 'Closing the last month of the year', r.month, 'Only after the loss is approved', 'Do not check this', 'Finance does it under Finance, Asset Management.')}
      <label>Loss of value of new equipment (% a year)<input class="pay-input" name="eq_rate" type="number" min="1" max="100" step="0.01" required value="${esc(r.rate)}"><small>20% means it is worth nothing after 5 years. Each asset can have its own rate.</small></label></div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true; const f = new FormData(box);
      try { await rpc('save_equipment_rules', { p: { on: f.get('eq_on') === 'yes', month: f.get('eq_month') === 'yes', rate: f.get('eq_rate') } }); K.applyOrg(await rpc('org_profile')); say('Equipment rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };
})();
