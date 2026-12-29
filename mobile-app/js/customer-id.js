// The basic ID check of a member who joined in the app: ID number, picture of the ID, photo and signature.
// The database says what is missing (my_id_check), keeps the number (save_my_id) and the pictures (member_doc_start,
// private storage, member_doc_save), and tells the branch when everything is there (send_my_id). The branch checks it
// under Registration, Check ID. Until then credit, transfers and withdrawals stay closed. Load after customer-pay.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, { esc, rpc } = A;
  const KINDS = ['Fayda NID', 'Kebele ID', 'Passport', 'Driver’s licence'], DOC = { 'Fayda NID': 'national_id', 'Kebele ID': 'kebele_id', Passport: 'passport' };

  // A panel in the look of the repay window. Also used by customer-money.js for the repayment plan.
  const css = document.createElement('style'), P = 'html body #phoneStage#phoneStage ';
  css.textContent = `${P}#vxPanel .vxr-panel{max-height:calc(100% - 70px);overflow-y:auto;overscroll-behavior:contain}${P}#vxPanel .vxr-head{position:sticky;top:-18px;z-index:2;margin-top:-14px;padding-top:14px;background:inherit}
    ${P}.vxi-row{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 0;border-bottom:1px solid rgba(128,140,130,.22);font-size:13px;line-height:1.4}${P}.vxi-row span{opacity:.75}${P}.vxi-row b{text-align:right;font-weight:700}
    ${P}.vxi-btn{flex:none;min-height:40px;padding:0 16px;border-radius:999px;border:1px solid rgba(128,140,130,.45);background:transparent;color:inherit;font-size:12.5px;font-weight:700;cursor:pointer}${P}.vxi-ok{color:#2FBF66;font-weight:700;font-size:12.5px}
    ${P}.vxi-err{min-height:18px;margin:8px 0;font-size:12.5px;color:#E5484D}${P}.vxi-p{margin:0 0 12px;font-size:13px;line-height:1.5;opacity:.85}${P}.vxi-pad{display:block;width:100%;height:150px;box-sizing:border-box;border:1px solid rgba(128,140,130,.55);border-radius:14px;background:#fff;touch-action:none;cursor:crosshair}
    ${P}.vxi-sel{width:100%;height:46px;margin-bottom:12px;padding:0 14px;border-radius:14px;border:1px solid rgba(128,140,130,.45);background:transparent;color:inherit;font:600 13px inherit}${P}.vxi-sel option{color:#111B12;background:#fff}
    ${P}.vxi-t{width:100%;border-collapse:collapse;font-size:12.5px;font-variant-numeric:tabular-nums}${P}.vxi-t th{padding:8px 0;text-align:left;font-weight:600;opacity:.7}${P}.vxi-t td{padding:9px 0;border-top:1px solid rgba(128,140,130,.22)}${P}.vxi-t :is(th,td):not(:first-child){text-align:right}${P}.vxi-t tr.paid td{opacity:.5}
    ${P}.vxr-plan{width:100%;min-height:44px;margin-top:8px;border:1px solid rgba(128,140,130,.4);border-radius:999px;background:transparent;color:inherit;font-size:13px;font-weight:700;cursor:pointer}${P}#calcLoanStep:empty{display:none}`;
  document.head.appendChild(css);
  window.vxPanel = (title, html) => {
    $('vxPanel')?.remove(); const s = document.createElement('div'); s.id = 'vxPanel'; s.setAttribute('role', 'dialog'); s.setAttribute('aria-label', title);
    s.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);z-index:265;display:flex;align-items:flex-end;justify-content:center';
    s.innerHTML = `<div class="vxr-panel"><div class="vxr-handle"></div><div class="vxr-head"><div><b class="vxr-title">${esc(title)}</b></div><button type="button" class="sheet-circle-btn" aria-label="Close" data-x>${vxHome.ic('close', 14)}</button></div>${html}</div>`;
    s.onclick = e => { if (e.target === s || e.target.closest('[data-x]')) s.remove(); }; $('phoneStage').appendChild(s); return s;
  };

  // toBlob waits until the page is idle, which can take long on a slow phone. This is done at once.
  const jpg = (c, q) => new Blob([Uint8Array.from(atob(c.toDataURL('image/jpeg', q).split(',')[1]), x => x.charCodeAt(0))], { type: 'image/jpeg' });
  // Phone pictures are large. They are made smaller here, which also removes the place where they were taken.
  async function small(file) {
    let img; try { img = await createImageBitmap(file); } catch (_) { throw new Error('This picture cannot be read. Choose a JPG or PNG picture'); }
    const k = Math.min(1, 1600 / Math.max(img.width, img.height)), c = document.createElement('canvas'); c.width = Math.round(img.width * k); c.height = Math.round(img.height * k);
    const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(img, 0, 0, c.width, c.height); return jpg(c, .85);
  }
  window.vxSmallPicture = small;
  async function save(type, blob) {
    const path = await rpc('member_doc_start', { p_member: await mine(), p_type: type, p_ext: 'jpg' });
    const up = await A.sb().storage.from('member-docs').upload(path, blob, { contentType: 'image/jpeg', upsert: false }); if (up.error) throw new Error('The picture could not be saved. ' + up.error.message);
    await rpc('member_doc_save', { p_path: path });
  }
  const mine = async () => (await rpc('my_id_check')).id;

  function pad(done) {
    const s = vxPanel('Your signature', '<p class="vxi-p">Sign in the white field with your finger or the mouse.</p><canvas class="vxi-pad" aria-label="Field for your signature"></canvas><p class="vxi-err" role="alert"></p><div style="display:flex;gap:8px"><button type="button" class="vxi-btn" data-clear style="min-height:48px">Clear</button><button type="button" class="vxr-pay" data-ok>Save signature</button></div>');
    const c = s.querySelector('canvas'), r = c.getBoundingClientRect(), x = c.getContext('2d'); c.width = r.width * 2; c.height = r.height * 2; let on = false, len = 0, at;
    const clear = () => { x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); len = 0; }; clear(); x.lineWidth = 5; x.lineCap = x.lineJoin = 'round'; x.strokeStyle = '#0B2A6B';
    const pos = e => { const b = c.getBoundingClientRect(); return [(e.clientX - b.left) * c.width / b.width, (e.clientY - b.top) * c.height / b.height]; };
    c.onpointerdown = e => { on = true; s.querySelector('.vxi-err').textContent = ''; at = pos(e); try { c.setPointerCapture(e.pointerId); } catch (_) { } }; c.onpointerup = c.onpointercancel = () => { on = false; };
    c.onpointermove = e => { if (!on) return; const p = pos(e); x.beginPath(); x.moveTo(...at); x.lineTo(...p); x.stroke(); len += Math.hypot(p[0] - at[0], p[1] - at[1]); at = p; };
    s.querySelector('[data-clear]').onclick = clear;
    s.querySelector('[data-ok]').onclick = () => { if (len < 150) { s.querySelector('.vxi-err').textContent = 'Sign in the white field first.'; return; } done(jpg(c, .9)); };
  }

  window.vxId = async function (problem) {
    let v; try { v = await rpc('my_id_check'); } catch (e) { return showToast(A.words(e)); }
    if (!v) return vxHome.tell('ID check', 'Your branch checks the papers of your institution. Please contact your branch.');
    if (v.done) return vxHome.tell('ID check', `${v.branch} has checked your ID. Everything is open.`);
    if (v.refused) return vxHome.tell('ID check', `${v.branch} did not accept your ID. Please contact the branch.`);
    const no = x => v.missing.includes(x), kind = KINDS.includes(v.id_type) ? v.id_type : v.fayda ? 'Fayda NID' : '', all = !v.missing.length;
    const row = (k, label, text) => `<div class="vxi-row"><div><b style="display:block;text-align:left">${label}</b><span>${text}</span></div>${no(k) ? `<button type="button" class="vxi-btn" data-add="${k}">Add</button>` : `<button type="button" class="vxi-btn" data-add="${k}" aria-label="${label}: added. Change it">✓ Change</button>`}</div>`;
    const s = vxPanel('ID check', `<p class="vxi-p">${all ? `Everything is here. ${esc(v.branch)} checks it and you get a message.` : `${esc(v.branch)} needs these four things. Credit, transfers and withdrawals open after the check. You can pay in and save already now.`}</p>
      ${row('ID number', 'ID number', no('ID number') ? 'Fayda, Kebele ID, passport or licence' : esc(`${kind || 'Number'} ${v.number}`))}${row('ID scan', 'Picture of your ID', 'All text must be easy to read')}${row('photo', 'Photo of you', 'Your face, without hat or sunglasses')}${row('signature', 'Signature', 'You sign on the screen')}
      <p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-send ${all ? '' : 'disabled'}>Send to my branch</button>`);
    const err = s.querySelector('.vxi-err'); err.textContent = typeof problem === 'string' ? problem : '';
    const store = async (type, get) => { err.textContent = ''; s.querySelectorAll('button:not([data-x])').forEach(b => { b.disabled = true; }); err.style.color = 'inherit'; err.textContent = 'Saving…'; try { await save(type, await get()); window.vxId(); } catch (e) { window.vxId(A.words(e)); } };
    const pick = (type, face) => { const f = document.createElement('input'); f.type = 'file'; f.accept = 'image/*'; f.setAttribute('capture', face ? 'user' : 'environment'); if (!matchMedia('(pointer: coarse)').matches) f.removeAttribute('capture'); f.onchange = () => f.files[0] && store(type, () => small(f.files[0])); f.click(); };
    s.querySelectorAll('[data-add]').forEach(b => { b.onclick = () => {
      const k = b.dataset.add;
      if (k === 'photo') return pick('photo', true);
      if (k === 'signature') return pad(blob => save('signature', blob).then(() => vxId(), e => vxId(A.words(e))));
      if (k === 'ID scan') return kind ? pick(DOC[kind] || 'other_id') : (err.textContent = 'Add the ID number first.');
      number(kind);
    }; });
    s.querySelector('[data-send]').onclick = async () => { try { await rpc('send_my_id'); s.remove(); vxHome.tell('Sent to your branch', `${v.branch} checks your ID now. You get a message here when it is done.`); } catch (e) { err.textContent = A.words(e); } };
  };
  function number(kind) {
    const s = vxPanel('ID number', `<select class="vxi-sel" aria-label="Kind of ID"><option value="">Choose the kind of ID</option>${KINDS.map(k => `<option ${k === kind ? 'selected' : ''}>${k}</option>`).join('')}</select><div class="vxr-field"><input aria-label="ID number" placeholder="Number of your ID" maxlength="40" autocomplete="off"></div><p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay">Save</button>`);
    s.querySelector('.vxr-pay').onclick = async () => { try { await rpc('save_my_id', { p_type: s.querySelector('select').value, p_number: s.querySelector('input').value }); vxId(); } catch (e) { s.querySelector('.vxi-err').textContent = A.words(e); } };
  }
})();
