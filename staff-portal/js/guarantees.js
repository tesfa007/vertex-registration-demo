// Guarantees of a loan: the collateral page, the one form for collateral, and the form for a member who guarantees.
// The same form is used for new collateral, for changes and for what members send from the app. The database checks
// everything (collateral_desk, save_collateral, add_guarantor, end_guarantee). Load after confirmations.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, opts, pill } = K, sb = () => window.vertexSupabase;
  const css = document.createElement('style');
  css.textContent = `.gu-box{padding:12px 14px;border-radius:12px;background:#F1FAF6;font-size:13px;line-height:1.5}.gu-box ul{margin:4px 0 0;padding-left:18px}.gu-h{margin:6px 0 0;font-size:13px;font-weight:700;color:var(--ink)}
    .gu-pics{display:flex;flex-wrap:wrap;gap:10px;margin-top:6px}.gu-pic{position:relative;width:88px;height:88px;border-radius:12px;overflow:hidden;border:1px solid rgba(21,79,75,.2);background:#F4F7F6;display:grid;place-items:center;font-size:11px;color:var(--mut)}.gu-pic img{width:100%;height:100%;object-fit:cover;display:block;cursor:zoom-in}
    .gu-pic button{position:absolute;top:4px;right:4px;width:24px;height:24px;border:0;border-radius:99px;background:rgba(8,40,36,.8);color:#fff;font-size:13px;line-height:1;cursor:pointer}.gu-add{width:88px;height:88px;border-radius:12px;border:1.5px dashed rgba(21,79,75,.4);background:transparent;color:var(--pri);font-size:12px;font-weight:600;cursor:pointer}
    .gu-list{list-style:none;margin:0;padding:0;display:grid;gap:10px}.gu-list>li{padding:12px 14px;border-radius:12px;border:1px solid rgba(21,79,75,.16);font-size:13px;line-height:1.5}.gu-list>li.off{opacity:.62}.gu-list b{font-size:14px;overflow-wrap:anywhere}.gu-top{display:flex;justify-content:space-between;gap:10px;align-items:flex-start}
    .gu-bar{height:8px;border-radius:99px;background:rgba(21,79,75,.12);overflow:hidden;margin:8px 0 14px}.gu-bar i{display:block;height:100%;background:#12B76A}.gu-kv{color:var(--mut);font-size:12.5px}`;
  document.head.appendChild(css);
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  /* ---------- pictures ---------- */
  async function small(file) {
    let img; try { img = await createImageBitmap(file); } catch (_) { throw new Error('This picture cannot be read. Choose a JPG, PNG or WEBP picture'); }
    const k = Math.min(1, 1600 / Math.max(img.width, img.height)), c = document.createElement('canvas'); c.width = Math.round(img.width * k); c.height = Math.round(img.height * k);
    const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(img, 0, 0, c.width, c.height);
    return new Promise(r => c.toBlob(r, 'image/jpeg', .85));
  }
  const links = async paths => { const url = {}; if (paths.length) ((await sb().storage.from('member-docs').createSignedUrls(paths, 600)).data || []).forEach(x => { if (x?.signedUrl) url[x.path] = x.signedUrl; }); return url; };
  // Shows pictures, and lets the person add or take away some. save(member) uploads the new ones and gives all paths back.
  function pictures(el, old, edit) {
    const list = old.map(path => ({ path }));
    const draw = () => {
      el.innerHTML = `<div class="gu-pics">${list.map((p, i) => `<div class="gu-pic">${p.url ? `<img src="${esc(p.url)}" alt="Picture ${i + 1}" data-see="${i}">` : p.gone ? 'Not found' : 'Loading'}${edit ? `<button type="button" data-out="${i}" aria-label="Remove picture ${i + 1}">✕</button>` : ''}</div>`).join('')}${edit && list.length < 8 ? '<button type="button" class="gu-add" data-more>Add picture</button>' : ''}</div>${!edit && !list.length ? '<span class="gu-kv">No pictures</span>' : ''}`;
    };
    el.addEventListener('click', async e => {
      const out = e.target.closest('[data-out]'), see = e.target.closest('[data-see]');
      if (out) { list.splice(+out.dataset.out, 1); draw(); }
      if (see) window.open(list[+see.dataset.see].url, '_blank', 'noopener');
      if (e.target.closest('[data-more]')) {
        const f = document.createElement('input'); f.type = 'file'; f.accept = 'image/jpeg,image/png,image/webp'; f.multiple = true;
        f.onchange = async () => { for (const x of [...f.files].slice(0, 8 - list.length)) try { const blob = await small(x); list.push({ blob, url: URL.createObjectURL(blob) }); } catch (er) { say(er.message, true); } draw(); }; f.click();
      }
    });
    draw(); links(old).then(u => { list.forEach(p => { if (p.path && !p.url) { p.url = u[p.path]; p.gone = !p.url; } }); draw(); });
    return { list, async save(member) {
      for (const p of list) if (!p.path) {
        if (!member) throw new Error('Choose the member first. The pictures are kept with the member');
        const path = await rpc('guarantee_doc_start', { p_member: member, p_ext: 'jpg' }), up = await sb().storage.from('member-docs').upload(path, p.blob, { contentType: 'image/jpeg', upsert: false });
        if (up.error) throw new Error('A picture could not be saved. ' + up.error.message);
        p.path = path;
      }
      return list.map(p => p.path);
    } };
  }
  window.vxGuaranteePics = pictures;

  /* ---------- the form for collateral ---------- */
  // o: { kinds, item, offer, loan: {id, number, member, member_id, amount}, loans, done }, from the member page also person: {id, name} and type
  window.vxCollateralForm = o => {
    const it = o.item, f0 = o.offer ? o.offer.data : it ? { ...it.data, name: it.name, value: it.data.estimated } : {}, kind = n => o.kinds.find(k => k.name === n);
    let member = o.offer?.member_id || o.loan?.member_id || it?.data.member_id || o.person?.id || null, pics;
    const x0 = f0.extras || {}, chosen = {}, has = it?.files || [];
    const forWhom = o.offer ? `<div class="gu-box full"><b>${esc(o.offer.member)}</b><br>offers this for loan ${esc(o.offer.number)}, ${etb(o.offer.amount)}. Compare the pictures with the original papers, then enter the value of the branch.</div>`
      : o.loan ? `<div class="gu-box full">For loan <b>${esc(o.loan.number)}</b> of ${esc(o.loan.member)}, ${etb(o.loan.amount)}</div>`
        : it ? `<div class="gu-box full">${esc(it.code)}${it.member ? `, ${esc(it.member)}` : ', no member is recorded'}</div>${it.data.member_id ? '' : `<label class="full">Member<div class="as-row" style="flex-wrap:nowrap"><input class="pay-input" name="q" placeholder="Member number or phone" autocomplete="off"><button type="button" class="as-btn alt" data-find>Find</button></div><small data-found>Papers and the approval need a member.</small></label>`}`
          : o.person ? (o.loans.length ? `<label class="full">Use it for a loan request<select class="pay-input" name="loan">${opts(o.loans.map(l => [l.id, `${l.number}, ${etb(l.amount)}`]), '', 'Not now')}</select></label>` : '')
          : `<label>Loan request<select class="pay-input" name="loan">${opts(o.loans.map(l => [l.id, `${l.number}, ${l.member}, ${etb(l.amount)}`]), '', 'Not for a request yet')}</select><small>It is linked at once.</small></label>
            <label data-who>Member<div class="as-row" style="flex-wrap:nowrap"><input class="pay-input" name="q" placeholder="Member number or phone" autocomplete="off"><button type="button" class="as-btn alt" data-find>Find</button></div><small data-found>The pictures are kept with the member.</small></label>`;
    const d = dialog(o.offer ? 'Check collateral from the app' : it ? 'Collateral ' + it.code : 'New collateral', `<div class="as-form">${forWhom}
      <h3 class="gu-h full">1. What it is</h3>
      <label>Type<select class="pay-input" name="category" required>${opts(o.kinds.map(k => [k.name, k.name]), kind(f0.category) ? f0.category : o.type || '', 'Choose')}</select></label>
      <label>Short name<input class="pay-input" name="name" required minlength="3" maxlength="100" value="${esc(f0.name || '')}" placeholder="For example: house in Bole"></label>
      <div class="full gu-box" data-need hidden></div>
      <div class="full as-form" data-details style="margin:0"></div>
      <h3 class="gu-h full">2. Owner and value</h3>
      <label>Owner<input class="pay-input" name="owner" required minlength="3" maxlength="100" value="${esc(f0.owner || o.person?.name || (o.loan ? o.loan.member.replace(/ \(.*/, '') : ''))}"></label>
      <label>Value (ETB)<input class="pay-input" name="value" type="number" min="1" step="0.01" inputmode="decimal" required value="${f0.value ?? ''}"><small data-cover></small></label>
      <label class="full">Insurance<input class="pay-input" name="insurance" maxlength="100" value="${esc(f0.insurance || '')}" placeholder="Company and policy number, if there is one"></label>
      <label>Insured amount (ETB)<input class="pay-input" name="insured_amount" type="number" min="0" step="0.01" inputmode="decimal" value="${esc(x0.insured_amount || '')}"></label>
      <label data-until>Insured until<input class="pay-input" name="insured_until" type="date" value="${esc(x0.insured_until || '')}"></label>
      <label>Value estimated on<input class="pay-input" name="valued_on" type="date" value="${esc(x0.valued_on || '')}"></label>
      <label>Estimated by<input class="pay-input" name="valued_by" maxlength="100" value="${esc(x0.valued_by || '')}" placeholder="Person or company"></label>
      <label>Ends on<input class="pay-input" name="valid_until" type="date" value="${esc(x0.valid_until || '')}"><small>For bonds, letters and rights that end.</small></label>
      <label class="full">Note<input class="pay-input" name="note" maxlength="300" value="${esc(x0.note || '')}"></label>
      <h3 class="gu-h full">3. Papers</h3><div class="full"><p class="as-sub" style="margin:0 0 8px">${esc(K.paperHint())} Papers can also be added later, but a loan cannot be approved without the needed ones.</p><ul class="cp-list" data-papers></ul></div>
      <h3 class="gu-h full">4. Other pictures</h3><div class="full" data-pics></div>
      ${o.offer ? '<div class="full"><button type="button" class="as-btn alt sm" data-refuse>Refuse this offer</button></div>' : ''}</div>`, {
      save: o.offer ? 'Accept this collateral' : o.loan ? 'Save and link' : 'Save', onSave: async (form, x) => {
        const loan = o.loan?.id || x.get('loan') || null; if (!it && !o.offer && !o.loan && !loan && !member) throw new Error('Choose the loan request, or find the member');
        const who = member || o.loans?.find(l => l.id === loan)?.member_id;
        const ready = []; for (const [paper, l] of Object.entries(chosen)) if (papers().includes(paper)) for (const f of l) ready.push([paper, await K.readyPaper(f)]);
        const extras = Object.fromEntries(['insured_amount', 'insured_until', 'valued_on', 'valued_by', 'valid_until', 'note'].map(k => [k, x.get(k) || '']));
        const details = Object.fromEntries([...form.querySelectorAll('[data-detail]')].map(i => [i.dataset.detail, i.value.trim()]));
        const all = { id: it?.id || null, guarantee: o.offer?.id || null, loan: o.offer ? null : loan, member: who, category: x.get('category'), name: x.get('name'), owner: x.get('owner'), value: x.get('value'), insurance: x.get('insurance'), details, extras, docs: await pics.save(who) };
        const id = o.person ? await rpc('save_member_collateral', { p_member: o.person.id, p_item: it?.id || null, p: all }) : await rpc('save_collateral', { p: all });
        // The collateral is saved now. A paper that fails can be sent again, so the form does not stop here.
        const bad = []; for (const [paper, r] of ready) try { await K.sendFile({ member: who, ready: r, title: paper.slice(0, 80), item: id, paper }); } catch (e) { bad.push(`${paper}: ${e.message}`); }
        if (bad.length) { o.done(); return say(`Collateral saved, but not every paper. ${bad[0]}`, true); }
        say(o.offer ? 'Collateral accepted. The member gets a message' : loan ? 'Collateral saved and linked' : 'Collateral saved'); o.done();
      }
    });
    const el = d.querySelector('form').elements, $ = s => d.querySelector(s);
    pics = pictures($('[data-pics]'), f0.docs || [], true);
    const papers = () => kind(el.category.value)?.papers || [];
    const drawPapers = () => { const l = papers(); $('[data-papers]').innerHTML = l.map((p, i) => `<li><div class="cp-top"><div><b>${esc(p)}</b>${chosen[p] ? `<div class="cp-chosen">${chosen[p].map(f => esc(f.name)).join(', ')}</div>` : ''}</div><div class="as-row">${has.some(f => f.paper === p) ? pill('Added', 'ok') : ''}<button type="button" class="as-btn alt sm" data-choose="${i}">${chosen[p] ? 'Change' : 'Choose file'}</button></div></div></li>`).join('') || '<li class="gu-kv">Choose the type first.</li>'; };
    $('[data-papers]').onclick = async e => { const b = e.target.closest('[data-choose]'); if (!b) return; const p = papers()[+b.dataset.choose], l = (await K.chooseFiles(K.colRules().files)).slice(0, K.colRules().pages); if (l.length) { chosen[p] = l; drawPapers(); } };
    const cover = () => { const k = kind(el.category.value), v = Number(el.value.value); $('[data-cover]').textContent = k && v ? `Covers up to ${etb(Math.min(v * k.percent / 100, k.most ?? Infinity))}${k.percent < 100 ? ` (${k.percent}% of the value)` : ''}${k.most != null && v * k.percent / 100 > k.most ? ', the most for this type' : ''}.` : ''; };
    const type = () => {
      const k = kind(el.category.value), box = $('[data-details]'), now = Object.fromEntries([...box.querySelectorAll('[data-detail]')].map(i => [i.dataset.detail, i.value])), need = $('[data-need]');
      box.innerHTML = (k?.details || []).map(t => { const v = now[t] ?? f0.details?.[t] ?? '', isDay = /until$|^date /i.test(t) && (!v || /^\d{4}-\d\d-\d\d$/.test(v)); return `<label>${esc(t)}<input class="pay-input" data-detail="${esc(t)}" ${isDay ? 'type="date"' : 'maxlength="100"'} ${it ? '' : 'required'} value="${esc(v)}"></label>`; }).join('');
      $('[data-until]').hidden = !!k?.details.some(t => /insurance valid until/i.test(t)); if ($('[data-until]').hidden) el.insured_until.value = ''; drawPapers();
      box.hidden = !k?.details.length; need.hidden = !k?.documents; need.innerHTML = k?.documents ? `<b>The branch needs</b><ul>${k.documents.split('\n').filter(t => t.trim()).map(t => `<li>${esc(t)}</li>`).join('')}</ul>` : ''; cover();
    };
    el.category.onchange = type; el.value.oninput = cover; type();
    if (el.loan) el.loan.onchange = () => { const l = o.loans.find(x => x.id === el.loan.value); $('[data-who]').hidden = !!l; if (l) { member = null; if (!el.owner.value) el.owner.value = l.member; } };
    if ($('[data-find]')) $('[data-find]').onclick = async () => { try { const m = await rpc('guarantor_lookup', { p_q: el.q.value }); member = m?.id || null; $('[data-found]').textContent = m ? `${m.name} (${m.number}), ${m.branch}` : 'No checked member has this number or phone.'; if (m && !el.owner.value) el.owner.value = m.name; } catch (x) { say(x.message, true); } };
    if ($('[data-refuse]')) $('[data-refuse]').onclick = async () => { const x = await K.sure('Refuse this collateral?', { yes: 'Refuse', red: true, reason: 'The member reads this in the app.', list: [['Collateral', f0.name], ['Member', o.offer.member]], run: a => rpc('end_guarantee', { p_id: o.offer.id, p_note: a.note }) }); if (x) { d.close(); say('Refused. The member gets a message'); o.done(); } };
    return d;
  };

  /* ---------- a member who guarantees ---------- */
  // s: { id, number, member_id, member_name, amount, cover, percent }
  window.vxGuarantorForm = (s, done) => {
    let m = null, pics;
    const d = dialog('Add a guarantor', `<div class="as-form"><div class="gu-box full">Loan <b>${esc(s.number)}</b> of ${esc(s.member_name)}, ${etb(s.amount)}. The guarantees cover ${etb(Math.min(s.cover, s.amount))} so far. A member can guarantee with up to ${Number(s.percent)}% of savings and shares, less own loans and other guarantees.</div>
      <label class="full">Member who guarantees<div class="as-row" style="flex-wrap:nowrap"><input class="pay-input" name="q" placeholder="Member number, phone or account number" autocomplete="off"><button type="button" class="as-btn alt" data-find>Find</button></div><small>The borrower can also be entered here, to use the own savings and shares.</small></label>
      <div class="full" data-m></div><label class="full">Amount guaranteed (ETB)<input class="pay-input" name="amount" type="number" min="100" step="0.01" inputmode="decimal" required value="${Math.max(0, s.amount - s.cover) || ''}"></label>
      <div class="full" data-form hidden><b style="font-size:13px">Picture of the signed form</b><div data-pics></div></div></div>`, {
      save: 'Add guarantor', onSave: async (_, x) => {
        if (!m) throw new Error('Find the member first');
        const r = await rpc('add_guarantor', { p: { loan: s.id, guarantor: m.id, amount: x.get('amount'), docs: m.app ? [] : await pics.save(s.member_id) } });
        say(r === 'Asked' ? `${m.name} gets the question in the app` : 'Guarantor added'); done();
      }
    });
    const $ = q => d.querySelector(q); pics = pictures($('[data-pics]'), [], true);
    $('[data-find]').onclick = async () => {
      try { m = await rpc('guarantor_lookup', { p_q: $('[name=q]').value }); } catch (x) { return say(x.message, true); }
      $('[data-form]').hidden = !m || m.app;
      $('[data-m]').innerHTML = !m ? '<p class="as-sub" style="margin:0">No checked member has this number.</p>' : `<div class="gu-box"><b>${esc(m.name)}</b> (${esc(m.number)}), ${esc(m.branch || '')}<br>Can guarantee up to <b>${etb(m.room)}</b> now.<br>${m.app ? 'This member uses the app and gives the answer there.' : 'This member does not use the app. A signed form is needed.'}</div>`;
    };
    $('[name=q]').onkeydown = e => { if (e.key === 'Enter') { e.preventDefault(); $('[data-find]').click(); } };
    return d;
  };

  /* ---------- the page Collateral Management ---------- */
  window.vxCollateralDesk = async box => {
    const s = await rpc('collateral_desk'), again = () => { window.vxCollateralDesk(box).catch(x => say(x.message, true)); window.vertexLoadLoans?.(); window.vxRefreshBadges?.(); };
    const wrap = (title, sub, head, rows, none, btn = '') => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title}</h3><p class="dash-card-sub">${sub}</p></div>${btn}</div>${rows ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head}</tr></thead><tbody>${rows}</tbody></table></div>` : `<p class="ld-note">${none}</p>`}</section>`;
    const pics = n => n ? `${n} picture${n === 1 ? '' : 's'}` : 'No pictures'; s.items.sort((a, b) => (b.check.can_review && b.check.ready) - (a.check.can_review && a.check.ready)); const toDo = s.items.filter(i => i.check.can_review && i.check.ready).length;
    const status = { Pending: 'waits', Approved: 'approved', Active: 'open', 'Written off': 'written off' };
    box.innerHTML = (s.offers.length ? wrap(`From the app, to check ${pill(String(s.offers.length), 'wait')}`, 'Members offered these for their loan. Look at the original papers before you accept', '<th>Collateral</th><th>Member</th><th>Loan</th><th class="ld-r">Value of the member (ETB)</th><th></th>',
      s.offers.map(g => `<tr><td><b>${esc(g.data.name)}</b><br><small>${esc(g.data.category)}, ${pics(g.data.docs?.length || 0)}</small></td><td>${esc(g.member)}<br><small>${esc(g.branch || '')}, ${esc(when(g.at))}</small></td><td><span class="cbs-code-chip">${esc(g.number)}</span></td><td class="ld-r">${etb(g.data.value).slice(4)}</td><td>${s.edit ? `<button type="button" class="as-btn sm" data-offer="${g.id}">Check</button>` : ''}</td></tr>`).join('')) : '')
      + wrap(`Collateral ${toDo ? pill(`${toDo} to approve`, 'wait') : ''}`, 'Property and papers that guarantee loans. Members who guarantee are added in the loan itself, under Credit Committee', '<th>Code</th><th>Collateral</th><th>Owner</th><th class="ld-r">Value (ETB)</th><th class="ld-r">Covers up to (ETB)</th><th>Loans</th><th>Status</th><th></th>',
        s.items.map(i => `<tr><td><span class="cbs-code-chip">${esc(i.code)}</span></td><td><b>${esc(i.name)}</b><br><small>${esc(i.data.category || 'No type')}, ${pics(i.data.docs?.length || 0)}</small><br>${i.status === 'Active' ? K.paperPill(i.check, i.files) + K.checkPill(i.check) : ''}${K.ended(i.data).map(t => pill(t, 'bad')).join('')}</td><td>${esc(i.data.owner || '')}<br><small>${esc([i.member, K.isSuper() && i.branch].filter(Boolean).join(', '))}</small></td><td class="ld-r">${etb(i.data.estimated).slice(4)}</td><td class="ld-r">${etb(i.cover).slice(4)}</td>
          <td>${i.loans.map(l => `<small>${esc(l.number)}, ${esc(l.member)} (${status[l.status]})</small>`).join('<br>') || '<small>None</small>'}</td><td>${pill(i.sold ? 'Sold for a loan' : i.status === 'Active' ? 'In use' : 'Off', i.status === 'Active' ? 'ok' : '')}</td><td><div class="as-row">${i.data.member_id ? `<button type="button" class="as-btn ${i.check.can_review && i.check.ready ? '' : 'alt '}sm" data-papers="${i.id}">${i.check.can_review && i.check.ready ? 'Check and approve' : 'Papers'}</button>` : s.edit ? `<button type="button" class="as-btn sm" data-open="${i.id}">Add member</button>` : ''}${s.edit ? `<button type="button" class="as-btn alt sm" data-open="${i.id}">Open</button>${i.loans.length || i.sold ? '' : `<button type="button" class="as-btn alt sm" data-flip="${i.id}">${i.status === 'Active' ? 'Switch off' : 'Switch on'}</button>`}` : ''}</div></td></tr>`).join(''), 'No collateral is registered yet.', s.edit ? '<button type="button" class="as-btn" data-new>New collateral</button>' : '');
    box.onclick = async e => {
      const b = e.target.closest('button'); if (!b) return; const base = { kinds: s.kinds, loans: s.loans, done: again };
      if ('new' in b.dataset) window.vxCollateralForm(base);
      else if (b.dataset.offer) window.vxCollateralForm({ ...base, offer: s.offers.find(x => x.id === b.dataset.offer) });
      else if (b.dataset.open) window.vxCollateralForm({ ...base, item: s.items.find(x => x.id === b.dataset.open) });
      else if (b.dataset.papers) { const i = s.items.find(x => x.id === b.dataset.papers); K.collateralPapers({ id: i.id, name: i.name, code: i.code, value: i.data.estimated, member: i.data.member_id, papers: i.papers, files: i.files, check: i.check, can: s.edit, done: again, again: async () => (await rpc('collateral_desk')).items.find(x => x.id === i.id) }); }
      else if (b.dataset.flip) { const i = s.items.find(x => x.id === b.dataset.flip); b.disabled = true; try { await rpc('save_register_item', { p_id: i.id, p_kind: 'collateral', p_data: { status: i.status === 'Active' ? 'Inactive' : 'Active' } }); say('Saved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } }
    };
  };
})();
