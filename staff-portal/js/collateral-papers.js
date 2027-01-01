// Papers of members and of collateral: reading a file, sending it, showing it, and the window with the papers of one collateral.
// The database decides who may add, see or remove a paper (member_file_start, member_file_save). Load after admin-suite.js, before guarantees.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K, sb = () => window.vertexSupabase;
  const css = document.createElement('style');
  css.textContent = `.cp-list{list-style:none;margin:0;padding:0;display:grid;gap:8px}.cp-list>li{padding:11px 13px;border:1px solid rgba(21,79,75,.16);border-radius:12px;font-size:13px}.cp-top{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap}.cp-top b{overflow-wrap:anywhere}
    .cp-files{display:grid;gap:6px;margin-top:8px}.cp-file{display:flex;align-items:center;gap:10px;min-width:0;padding-top:6px;border-top:1px solid rgba(21,79,75,.08)}.cp-file img,.cp-file i{width:44px;height:44px;border-radius:8px;object-fit:cover;flex:none;background:#EEF4F3;display:grid;place-items:center;font-style:normal;font-size:10px;font-weight:700;color:var(--mut)}.cp-file span{flex:1;min-width:0;overflow-wrap:anywhere;font-size:12.5px;color:var(--mut)}
    .cp-links{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}.cp-chosen{font-size:12px;color:var(--pri);overflow-wrap:anywhere}`;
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
  // o: { member, ready, kind, title, item, paper }
  K.sendFile = async o => {
    const [ext, blob] = o.ready, path = await rpc('member_file_start', { p_member: o.member, p_ext: ext }), up = await sb().storage.from('member-docs').upload(path, blob, { contentType: blob.type, upsert: false });
    if (up.error) throw new Error(up.error.message);
    return rpc('member_file_save', { p_path: path, p_kind: o.kind || null, p_title: o.title, p_item: o.item || null, p_paper: o.paper || null });
  };
  K.fileLinks = async paths => { const u = {}; if (paths.length) ((await sb().storage.from('member-docs').createSignedUrls(paths, 900)).data || []).forEach(x => { if (x?.signedUrl) u[x.path] = x.signedUrl; }); return u; };
  K.removeFile = (id, title, done) => dialog('Remove the file', `<p><b>${esc(title)}</b></p><div class="as-form"><label class="full">Reason<textarea class="pay-input" name="why" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`, { save: 'Remove', onSave: async (_, d) => { await rpc('member_file_remove', { p_id: id, p_why: d.get('why') }); say('File removed'); done(); } });
  // Lets a person choose one or more files. Every file is read and checked before anything is sent.
  K.chooseFiles = () => new Promise(res => { const i = document.createElement('input'); i.type = 'file'; i.accept = 'image/*,application/pdf'; i.multiple = true; i.onchange = () => res([...i.files].slice(0, 10)); i.oncancel = () => res([]); i.click(); });

  // How many of the papers on the list are there. Another paper does not count.
  K.paperCount = (papers, files) => papers.filter(p => files.some(f => f.paper === p)).length;
  K.paperPill = (papers, files) => { const n = K.paperCount(papers, files); return pill(`${n} of ${papers.length} papers`, n === papers.length ? 'ok' : 'wait'); };
  K.ended = d => { const u = d?.extras?.insured_until || Object.entries(d?.details || {}).find(([k, v]) => /insurance valid until/i.test(k) && /^\d{4}-\d\d-\d\d$/.test(v))?.[1], t = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' }); return [u && u < t && 'Insurance ended', d?.extras?.valid_until && d.extras.valid_until < t && 'Ended'].filter(Boolean); };
  // Small links to the papers, for pages that only show them.
  K.paperLinks = async (el, files) => { const u = await K.fileLinks(files.map(f => f.path)); el.className = 'cp-links'; el.innerHTML = files.map(f => u[f.path] ? `<a class="as-btn alt sm" href="${esc(u[f.path])}" target="_blank" rel="noopener">${esc(f.paper)}</a>` : `<span class="as-sub">${esc(f.paper)}: cannot be opened</span>`).join(''); };

  // The papers of one collateral. o: { id, name, code, member, papers, files, can, done }
  K.collateralPapers = o => {
    let files = o.files.slice(), url = {}, busy = '', changed = false;
    const d = dialog('Papers of ' + o.code, `<p class="as-sub" style="margin:0 0 12px"><b style="color:var(--ink)">${esc(o.name)}</b><br>Pictures or PDF, up to 5 MB each. One paper can have several pages.</p><div data-out></div>`), out = d.querySelector('[data-out]');
    const draw = () => {
      const list = [...o.papers, ...new Set(files.map(f => f.paper).filter(p => !o.papers.includes(p) && p !== 'Other paper')), 'Other paper'];
      out.innerHTML = `<ul class="cp-list">${list.map((p, i) => { const l = files.filter(f => f.paper === p); return `<li><div class="cp-top"><b>${esc(p)}</b><div class="as-row">${l.length ? pill('Added', 'ok') : p === 'Other paper' ? '' : pill('Missing', 'wait')}${o.can && (o.papers.includes(p) || p === 'Other paper') ? `<button type="button" class="as-btn ${l.length ? 'alt ' : ''}sm" data-up="${i}" ${busy ? 'disabled' : ''}>${busy === p ? 'Saving' : l.length ? 'Add page' : 'Upload'}</button>` : ''}</div></div>
        ${l.length ? `<div class="cp-files">${l.map(f => `<div class="cp-file">${/\.pdf$/.test(f.path) ? '<i>PDF</i>' : url[f.path] ? `<img src="${esc(url[f.path])}" alt="${esc(p)}">` : '<i></i>'}<span>${esc(f.by || '')}<br>${esc(when(f.at))}</span><div class="as-row">${url[f.path] ? `<a class="as-btn alt sm" href="${esc(url[f.path])}" target="_blank" rel="noopener">Open</a>` : ''}${o.can ? `<button type="button" class="as-btn alt sm" data-rm="${f.id}">Remove</button>` : ''}</div></div>`).join('')}</div>` : ''}</li>`; }).join('')}</ul>`;
      out.onclick = async e => {
        const up = e.target.closest('[data-up]'), rm = e.target.closest('[data-rm]');
        if (rm) { const f = files.find(x => x.id === rm.dataset.rm); K.removeFile(f.id, f.paper, () => { files = files.filter(x => x !== f); changed = true; draw(); }); }
        if (!up) return; const paper = list[+up.dataset.up], chosen = await K.chooseFiles(); if (!chosen.length) return;
        busy = paper; draw();
        try { const ready = []; for (const f of chosen) ready.push(await K.readyFile(f)); for (const r of ready) { const id = await K.sendFile({ member: o.member, ready: r, title: paper.slice(0, 80), item: o.id, paper }); changed = true; files.push({ id, paper, path: '', at: new Date().toISOString(), by: 'You' }); } say(chosen.length === 1 ? 'Paper saved' : `${chosen.length} pages saved`); } catch (x) { say(x.message, true); }
        busy = ''; if (o.again) try { files = (await o.again()).slice(); url = await K.fileLinks(files.map(f => f.path)); } catch (_) { /* the list without new links stays */ } draw();
      };
    };
    draw(); K.fileLinks(files.map(f => f.path)).then(u => { url = u; draw(); });
    d.addEventListener('close', () => { if (changed) o.done(); });
    return d;
  };
})();
