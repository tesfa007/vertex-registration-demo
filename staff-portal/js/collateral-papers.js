// Papers of members and of collateral: reading a file, sending it, showing it, and the window with the papers of one collateral.
// The database decides who may add, see or remove a paper (member_file_start, member_file_save). Load after admin-suite.js, before guarantees.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K, sb = () => window.vertexSupabase;
  const css = document.createElement('style');
  css.textContent = `.cp-list{list-style:none;margin:0;padding:0;display:grid;gap:8px}.cp-list>li{padding:11px 13px;border:1px solid rgba(21,79,75,.16);border-radius:12px;font-size:13px}.cp-top{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap}.cp-top b{overflow-wrap:anywhere}
    .cp-files{display:grid;gap:6px;margin-top:8px}.cp-file{display:flex;align-items:center;gap:10px;min-width:0;padding-top:6px;border-top:1px solid rgba(21,79,75,.08)}.cp-file img,.cp-file i{width:44px;height:44px;border-radius:8px;object-fit:cover;flex:none;background:#EEF4F3;display:grid;place-items:center;font-style:normal;font-size:10px;font-weight:700;color:var(--mut)}.cp-file span{flex:1;min-width:0;overflow-wrap:anywhere;font-size:12.5px;color:var(--mut)}
    .cp-chosen{font-size:12px;color:var(--pri);overflow-wrap:anywhere}`;
  document.head.appendChild(css);

  // A picture becomes a JPG of a normal size. A PDF is kept as it is.
  K.readyFile = async file => {
    const no = t => new Error(file?.name ? `${file.name}: ${t}` : t);
    if (!file?.size) throw no('Choose a file');
    if (file.type === 'application/pdf' || /\.pdf$/i.test(file.name)) { if (file.size > 5242880) throw no('This PDF is larger than 5 MB'); if (new TextDecoder().decode(new Uint8Array(await file.slice(0, 5).arrayBuffer())) !== '%PDF-') throw no('This is not a real PDF file'); return ['pdf', new Blob([file], { type: 'application/pdf' })]; }
    let img; try { img = await createImageBitmap(file); } catch (_) { throw no('This file cannot be read. Choose a picture or a PDF'); }
    const k = Math.min(1, 2000 / Math.max(img.width, img.height)), c = document.createElement('canvas'); c.width = Math.round(img.width * k); c.height = Math.round(img.height * k); const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(img, 0, 0, c.width, c.height);
    return ['jpg', await new Promise(r => c.toBlob(r, 'image/jpeg', .88))];
  };
  // Limits of the Head Office for the papers of collateral.
  K.colRules = () => ({ papers: 'stop', files: 'both', pages: 10, mb: 5, ...window.vxOrg?.collateral_rules });
  K.paperHint = () => { const r = K.colRules(); return `${{ both: 'Pictures or PDF', pdf: 'PDF only', picture: 'Pictures only' }[r.files]}, up to ${r.mb} MB each and ${r.pages} file${r.pages === 1 ? '' : 's'} for one paper.`; };
  K.readyPaper = async f => {
    const r = K.colRules(), x = await K.readyFile(f);
    if (r.files === 'pdf' && x[0] !== 'pdf' || r.files === 'picture' && x[0] === 'pdf') throw new Error(`${f.name}: the Head Office allows only ${r.files === 'pdf' ? 'PDF files' : 'pictures'} for collateral`);
    if (x[1].size > r.mb * 1048576) throw new Error(`${f.name}: this file is larger than ${r.mb} MB`); return x;
  };
  // o: { member, ready, kind, title, item, paper }
  K.sendFile = async o => {
    const [ext, blob] = o.ready, path = await rpc('member_file_start', { p_member: o.member, p_ext: ext }), up = await sb().storage.from('member-docs').upload(path, blob, { contentType: blob.type, upsert: false });
    if (up.error) throw new Error(up.error.message);
    return rpc('member_file_save', { p_path: path, p_kind: o.kind || null, p_title: o.title, p_item: o.item || null, p_paper: o.paper || null });
  };
  K.fileLinks = async paths => { const u = {}; if (paths.length) ((await sb().storage.from('member-docs').createSignedUrls(paths, 900)).data || []).forEach(x => { if (x?.signedUrl) u[x.path] = x.signedUrl; }); return u; };
  K.removeFile = (id, title, done) => dialog('Remove the file', `<p><b>${esc(title)}</b></p><div class="as-form"><label class="full">Reason<textarea class="pay-input" name="why" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`, { save: 'Remove', onSave: async (_, d) => { await rpc('member_file_remove', { p_id: id, p_why: d.get('why') }); say('File removed'); done(); } });
  // Lets a person choose one or more files. Every file is read and checked before anything is sent.
  K.chooseFiles = kind => new Promise(res => { const i = document.createElement('input'); i.type = 'file'; i.accept = { pdf: 'application/pdf', picture: 'image/*' }[kind] || 'image/*,application/pdf'; i.multiple = true; i.onchange = () => res([...i.files].slice(0, 10)); i.oncancel = () => res([]); i.click(); });

  // How many of the needed papers are there, and where the approval stands. c: what collateral_state gives.
  K.paperPill = (c, files) => { const n = c.needed.filter(p => files.some(f => f.paper === p)).length, x = c.needed.length - c.missing.length - n; return pill(`${n} of ${c.needed.length} papers${x > 0 ? `, ${x} by exception` : ''}`, c.missing.length ? 'wait' : 'ok'); };
  K.checkPill = c => c.status === 'Approved' ? pill('Approved', 'ok') : c.status === 'Refused' ? pill('Refused', 'bad') : pill(c.ready ? 'To approve' : 'Papers missing', 'wait');
  K.ended = d => { const u = d?.extras?.insured_until || Object.entries(d?.details || {}).find(([k, v]) => /insurance valid until/i.test(k) && /^\d{4}-\d\d-\d\d$/.test(v))?.[1], t = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' }); return [u && u < t && 'Insurance ended', d?.extras?.valid_until && d.extras.valid_until < t && 'Ended'].filter(Boolean); };
  // The papers and the approval of one collateral. o: { id, name, code, member, papers, files, check, can, done, again }, again gives { files, check }
  K.collateralPapers = o => {
    let files = o.files.slice(), c = o.check, url = {}, busy = '', changed = false;
    const d = dialog('Papers of ' + o.code, `<p class="as-sub" style="margin:0 0 12px"><b style="color:var(--ink)">${esc(o.name)}</b><br>${esc(K.paperHint())}</p><div data-state></div><div data-out></div>`), out = d.querySelector('[data-out]');
    const fresh = async () => { const x = await o.again(); files = x.files.slice(); c = x.check; url = await K.fileLinks(files.map(f => f.path)); draw(); };
    const state = () => {
      const by = c.by ? ` by ${esc(c.by)}, ${esc(when(c.at))}` : '', lines = [
        c.status === 'Approved' ? `Approved${by}.${c.note ? ` ${esc(c.note)}` : ''}` : c.status === 'Refused' ? `Refused${by}. ${esc(c.note || '')} Change the collateral to ask again.` : !c.ready ? `${c.missing.length} needed paper${c.missing.length === 1 ? ' is' : 's are'} missing, so a loan with this collateral cannot be approved.` : `Waits for the approval of the ${esc(c.who)}.`,
        c.status === 'Waiting' && c.mine ? 'You entered it, or it is yours, so another person decides.' : '',
        c.waived.length ? `Exception by ${esc(c.waived_by || '')}: ${c.waived.map(esc).join('; ')}. ${esc(c.waive_note || '')}` : ''].filter(Boolean);
      d.querySelector('[data-state]').innerHTML = `<div class="gu-box" style="margin-bottom:12px"><div class="as-row" style="margin-bottom:6px">${K.paperPill(c, files)}${K.checkPill(c)}</div>${lines.map(l => `<div>${l}</div>`).join('')}
        ${c.can_review || c.can_waive && (c.missing.length || c.waived.length) ? `<div class="as-row" style="margin-top:10px">${c.can_review && c.ready ? '<button type="button" class="as-btn sm" data-yes>Approve collateral</button>' : ''}${c.can_review ? '<button type="button" class="as-btn alt sm" data-no>Refuse</button>' : ''}${c.can_waive && (c.missing.length || c.waived.length) ? '<button type="button" class="as-btn alt sm" data-except>Exception for missing papers</button>' : ''}</div>` : ''}</div>`;
    };
    d.querySelector('[data-state]').onclick = async e => {
      const yes = e.target.closest('[data-yes]'), no = e.target.closest('[data-no]');
      try {
        if (yes || no) { const x = await K.sure(yes ? 'Approve this collateral?' : 'Refuse this collateral?', { yes: yes ? 'Approve' : 'Refuse', red: !yes, list: [['Collateral', o.name], ['Code', o.code], ['Value', 'ETB ' + Number(o.value || 0).toLocaleString('en-US', { minimumFractionDigits: 2 })]], ...(yes ? { check: 'I compared the papers with the originals' } : { reason: 'The person who entered it reads this.' }), run: a => rpc('review_collateral', { p_item: o.id, p_yes: !!yes, p_note: a.note || null }) }); if (x) { changed = true; say(yes ? 'Collateral approved' : 'Collateral refused'); await fresh(); } }
        if (e.target.closest('[data-except]')) dialog('Exception for missing papers', `<p class="as-sub" style="margin:0 0 10px">A loan can go on without the papers that you choose. Your name and the reason stay on record.</p><div class="as-checks">${[...c.missing, ...c.waived].map(p => `<label class="as-check"><input type="checkbox" name="p" value="${esc(p)}" ${c.waived.includes(p) ? 'checked' : ''}> <span>${esc(p)}</span></label>`).join('')}</div><div class="as-form" style="margin-top:12px"><label class="full">Reason<textarea class="pay-input" name="why" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`, { save: 'Save exception', onSave: async (_, f) => { await rpc('waive_collateral_papers', { p_item: o.id, p_papers: f.getAll('p'), p_note: f.get('why') }); changed = true; say('Exception saved'); await fresh(); } });
      } catch (x) { say(x.message, true); }
    };
    const draw = () => {
      state();
      const list = [...o.papers, ...new Set(files.map(f => f.paper).filter(p => !o.papers.includes(p) && p !== 'Other paper')), 'Other paper'];
      out.innerHTML = `<ul class="cp-list">${list.map((p, i) => { const l = files.filter(f => f.paper === p); return `<li><div class="cp-top"><b>${esc(p)}</b><div class="as-row">${l.length ? pill('Added', 'ok') : c.waived.includes(p) ? pill('Exception', 'review') : c.needed.includes(p) ? pill('Missing', 'wait') : pill('Optional', '')}${o.can && (o.papers.includes(p) || p === 'Other paper') ? `<button type="button" class="as-btn ${l.length ? 'alt ' : ''}sm" data-up="${i}" ${busy ? 'disabled' : ''}>${busy === p ? 'Saving' : l.length ? 'Add page' : 'Upload'}</button>` : ''}</div></div>
        ${l.length ? `<div class="cp-files">${l.map(f => `<div class="cp-file">${/\.pdf$/.test(f.path) ? '<i>PDF</i>' : url[f.path] ? `<img src="${esc(url[f.path])}" alt="${esc(p)}">` : '<i></i>'}<span>${esc(f.by || '')}<br>${esc(when(f.at))}</span><div class="as-row">${url[f.path] ? `<a class="as-btn alt sm" href="${esc(url[f.path])}" target="_blank" rel="noopener">Open</a>` : ''}${o.can ? `<button type="button" class="as-btn alt sm" data-rm="${f.id}">Remove</button>` : ''}</div></div>`).join('')}</div>` : ''}</li>`; }).join('')}</ul>`;
      out.onclick = async e => {
        const up = e.target.closest('[data-up]'), rm = e.target.closest('[data-rm]');
        if (rm) { const f = files.find(x => x.id === rm.dataset.rm); K.removeFile(f.id, f.paper, () => { changed = true; fresh().catch(x => say(x.message, true)); }); }
        if (!up) return; const paper = list[+up.dataset.up], chosen = await K.chooseFiles(K.colRules().files); if (!chosen.length) return;
        busy = paper; draw();
        try { const ready = []; for (const f of chosen) ready.push(await K.readyPaper(f)); for (const r of ready) { await K.sendFile({ member: o.member, ready: r, title: paper.slice(0, 80), item: o.id, paper }); changed = true; } say(chosen.length === 1 ? 'Paper saved' : `${chosen.length} pages saved`); } catch (x) { say(x.message, true); }
        busy = ''; try { await fresh(); } catch (_) { draw(); }
      };
    };
    draw(); K.fileLinks(files.map(f => f.path)).then(u => { url = u; draw(); });
    d.addEventListener('close', () => { if (changed) o.done(); });
    return d;
  };

  /* ---------- the rules of the Head Office ---------- */
  K.collateralRules = async box => {
    const s = await rpc('collateral_rules_page'), R = s.rules, off = s.can ? '' : 'disabled', sel = (n, v, l) => `<select class="pay-input" name="${n}" ${off}>${K.opts(l, String(v))}</select>`, lines = t => t.split('\n').filter(Boolean);
    const etb = v => Number(v).toLocaleString('en-US');
    const grid = (head, rows) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head.map(h => `<th>${h}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>`;
    box.innerHTML = `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Limits for all branches</h3><p class="dash-card-sub">${s.can ? 'Set by the Head Office. A change counts at once, also for loans that are still waiting.' : 'Set by the Head Office.'}</p></div></div><form data-rules><p class="as-err" role="alert" hidden></p><div class="as-form">
        <label>When a needed paper is missing${sel('papers', R.papers, [['stop', 'The loan cannot be approved'], ['warn', 'Only a warning']])}</label>
        <label>Who may allow an exception${sel('waive', R.waive, [['gm', 'General Manager'], ['manager', 'General Manager and Branch Manager'], ['nobody', 'Nobody']])}</label>
        <label>A Branch Manager approves up to (ETB)<input class="pay-input" name="manager_max" type="number" min="0" step="0.01" inputmode="decimal" required value="${esc(R.manager_max)}" ${off}><small>Value of the collateral. Above it, the General Manager approves.</small></label>
        <label>Kind of files${sel('files', R.files, [['both', 'Pictures and PDF'], ['pdf', 'PDF only'], ['picture', 'Pictures only']])}</label>
        <label>Most files for one paper<input class="pay-input" name="pages" type="number" min="1" max="20" required value="${esc(R.pages)}" ${off}></label>
        <label>Largest file (MB)<input class="pay-input" name="mb" type="number" min="1" max="5" required value="${esc(R.mb)}" ${off}></label>
        <label class="full">Papers needed for every type, one per line<textarea class="pay-input" name="common" rows="3" ${off}>${esc(R.common)}</textarea></label>
        <label class="full">Letter of the owner, when the owner is another person${sel('owner_letter', R.owner_letter, [['true', 'Needed'], ['false', 'Not needed']])}</label></div>${s.can ? '<div class="as-row" style="margin-top:14px"><button class="as-btn">Save limits</button></div>' : ''}</form></section>
      <section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Papers and amounts of each type</h3><p class="dash-card-sub">A loan cannot be approved while a needed paper is missing</p></div></div>${grid(['Type', 'Needed papers', 'Other papers', 'Largest loan', ''], s.types.map(t => `<tr><td><b>${esc(t.name)}</b>${t.status === 'Active' ? '' : '<div class="as-sub">Not in use</div>'}</td><td>${lines(t.papers).map(esc).join('<br>') || '<span class="as-sub">None</span>'}</td><td>${lines(t.papers_more).map(esc).join('<br>') || '<span class="as-sub">None</span>'}</td><td>${Number(t.max_ltv)}% of the value${t.max_loan == null ? '' : `<div class="as-sub">up to ETB ${etb(t.max_loan)}</div>`}</td><td>${s.can ? `<button type="button" class="as-btn alt sm" data-type="${t.id}">Change</button>` : ''}</td></tr>`))}</section>`;
    const f = box.querySelector('[data-rules]'), err = f.querySelector('.as-err');
    f.onsubmit = async e => { e.preventDefault(); const b = f.querySelector('.as-btn'); if (!b) return; b.disabled = true; err.hidden = true; try { await rpc('save_collateral_rules', { p: Object.fromEntries(new FormData(f)) }); K.applyOrg(await rpc('org_profile')); say('Limits saved'); } catch (x) { err.textContent = x.message; err.hidden = false; } b.disabled = false; };
    box.onclick = e => {
      const b = e.target.closest('[data-type]'), t = b && s.types.find(x => x.id === b.dataset.type); if (!t) return;
      dialog(t.name, `<div class="as-form"><label class="full">Needed papers, one per line<textarea class="pay-input" name="papers" rows="6">${esc(t.papers)}</textarea></label><label class="full">Other papers that can be added, one per line<textarea class="pay-input" name="papers_more" rows="3">${esc(t.papers_more)}</textarea></label><label>Largest loan (% of the value)<input class="pay-input" name="max_ltv" type="number" min="1" max="100" step="0.01" required value="${esc(t.max_ltv)}"></label><label>Largest loan (ETB)<input class="pay-input" name="max_loan" type="number" min="1" step="0.01" value="${esc(t.max_loan ?? '')}" placeholder="No limit"></label></div>`, { save: 'Save', onSave: async (_, d) => { await rpc('save_collateral_type', { p_id: t.id, p: Object.fromEntries(d) }); say('Saved'); K.collateralRules(box).catch(x => say(x.message, true)); } });
    };
  };
})();
