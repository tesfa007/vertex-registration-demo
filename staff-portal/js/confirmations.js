// One question before an important step, and one clear message after it. Also the approve area of the two
// windows that check a member (member-checks.js, institutions.js). Load right after admin-suite.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, rpc, dialog, roleName } = K;
  const css = document.createElement('style');
  css.textContent = `.as-dialog footer.vx-bar{flex-wrap:wrap;align-items:center}.vx-bar p{flex:1 1 240px;margin:0;font-size:12.5px;line-height:1.45;color:var(--mut)}.vx-bar p b{color:var(--ink)}
    .vx-done{display:flex;gap:14px;align-items:flex-start}.vx-done i{flex:none;width:38px;height:38px;border-radius:50%;display:grid;place-items:center;background:#E3F7EC;color:#0B7A43;font:700 19px/1 inherit}.vx-done i.no{background:#FBEAEA;color:#B42318}.vx-done p{margin:0 0 6px;line-height:1.5}
    .as-dialog.vx-ask{width:min(480px,calc(100vw - 24px))}.vx-ask .body>p{margin:0 0 10px;line-height:1.5}.vx-red{background:#B42318!important;color:#fff!important}
    .vx-pic{display:block;min-height:60px}.vx-pic img{display:block;max-width:100%;max-height:150px;border-radius:8px;border:1px solid rgba(21,79,75,.2)}.vx-pic[data-state=wait] img,.vx-pic[data-state=bad] img{position:absolute;width:1px;height:1px;opacity:0}.vx-pic small{display:block;font-weight:500;line-height:1.4;color:var(--mut)}.vx-pic[data-state=bad] small{color:#B42318}`;
  document.head.appendChild(css);
  const kv = list => `<div class="as-kv">${list.filter(x => x && x[1]).map(([l, v]) => `<div><span>${esc(l)}</span>${esc(v)}</div>`).join('')}</div>`;

  // Answers null when the person goes back, else { note, form }. o: yes (button), list [[label, value]], text, html, red, reason ('' = may stay empty), check (sentence to tick).
  const sure = (title, o = {}) => new Promise(res => {
    let out = null;
    const d = dialog(title, `${o.text ? `<p>${esc(o.text)}</p>` : ''}${o.list ? kv(o.list) : ''}${o.html || ''}
      ${o.reason !== undefined ? `<div class="as-form" style="margin-top:12px"><label class="full">Reason${o.optional ? ' (optional)' : ''}<textarea class="pay-input" name="note" rows="2" maxlength="300" ${o.optional ? '' : 'required minlength="5"'}></textarea>${o.reason ? `<small>${esc(o.reason)}</small>` : ''}</label></div>` : ''}
      ${o.check ? `<label class="as-check" style="margin-top:12px"><input type="checkbox" name="seen" required> <span>${esc(o.check)}</span></label>` : ''}`, {
      save: o.yes || 'Yes, continue',
      onSave: async (f, data) => {
        const note = String(data.get('note') || '').trim();
        if (o.reason !== undefined && !o.optional && note.length < 5) throw new Error('Write a short reason');
        const r = { note, data }; if (o.run) r.result = await o.run(r); out = r;
      }
    });
    d.classList.add('vx-ask');
    d.querySelector('[data-x]').textContent = 'Go back';
    if (o.red) d.querySelector('footer .as-btn:not(.alt)').classList.add('vx-red');
    d.addEventListener('close', () => res(out));
  });
  const finished = (title, lines, { no, more } = {}) => {
    const d = dialog(title, `<div class="vx-done"><i class="${no ? 'no' : ''}" aria-hidden="true">${no ? '✕' : '✓'}</i><div role="status">${[].concat(lines).filter(Boolean).map(l => `<p>${esc(l)}</p>`).join('')}</div></div>`, { save: 'Close', onSave: () => { } });
    d.classList.add('vx-ask'); const x = d.querySelector('[data-x]');
    if (more) { x.textContent = more[0]; x.onclick = () => { d.close(); more[1](); }; } else x.remove();
    return d;
  };

  /* ---------- pictures: say so when one is loading, broken or far too small ---------- */
  const pic = (u, label) => u ? `<span class="vx-pic" data-state="wait"><a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="${esc(label)}"></a><small>Loading the picture</small></span>`
    : '<span class="vx-pic" data-state="bad"><small>On file, but the picture could not be opened. Add it again.</small></span>';
  const watchPics = form => form.querySelectorAll('.vx-pic img').forEach(i => {
    const box = i.closest('.vx-pic'), t = box.querySelector('small');
    const bad = m => { box.dataset.state = 'bad'; t.textContent = m; };
    const fine = () => { if (i.naturalWidth < 40 || i.naturalHeight < 20) return bad('This picture is empty or far too small. Add it again.'); box.dataset.state = 'ok'; t.textContent = ''; };
    i.onload = fine; i.onerror = () => bad('This picture cannot be opened. Add it again.');
    if (i.complete) i.naturalWidth ? fine() : i.onerror();
  });

  /* ---------- the approve area: always there until the member is approved ---------- */
  // o: { s: answer of member_check, docs: [[key, label]], approve: () => Promise, done: () => void, after: [sentences], close, again }
  async function approveBar(form, o) {
    const { s } = o, bar = document.createElement('footer'); bar.className = 'vx-bar';
    let who = null;
    const names = () => who.people.slice(0, 3).map(p => `${p.name} (${roleName(p.role)})`).join(', ') + (who.people.length > 3 ? ` and ${who.people.length - 3} more` : '');
    const draw = () => {
      const last = who?.head_office && !s.blocked, ready = s.can_verify && !s.blocked && !s.missing.length && !last;
      const why = s.missing.length ? `<b>Cannot be approved yet.</b> Still missing: ${esc(s.missing.join(', '))}.${s.blocked ? ' ' + esc(s.blocked) + '.' : ''}` : s.blocked ? `<b>Another officer must approve.</b> ${esc(s.blocked)}.` : last ? '<b>Head Office gives the final approval.</b>' : !s.can_verify ? '<b>Your role cannot approve members.</b>' : '';
      const ask = !ready && !s.missing.length && who, sentBack = s.can_verify && o.docs.length;
      bar.innerHTML = `<p>${why || 'Compare the details and pictures with the originals, then approve.'}${ask ? (who.people.length ? ` Can approve: ${esc(names())}.` : ' Nobody else can approve yet. A Super Admin can give another person this right.') : ''}</p>
        ${sentBack ? '<button type="button" class="as-btn alt" data-back>Send back</button>' : ''}
        ${ask && who.people.length ? `<button type="button" class="as-btn alt" data-asknow ${who.asked ? 'disabled' : ''}>${who.asked ? 'Asked, waiting' : 'Ask for approval'}</button>` : ''}
        <button type="button" class="as-btn" data-approve ${ready ? '' : 'disabled'}>Approve</button>`;
      const on = (k, f) => { const b = bar.querySelector(`[data-${k}]`); if (b) b.onclick = f; };
      on('approve', async () => {
        const bad = form.querySelectorAll('.vx-pic[data-state=bad]').length, wait = form.querySelectorAll('.vx-pic[data-state=wait]').length;
        const err = form.querySelector('.as-err');
        if (bad || wait) { err.textContent = bad ? 'One or more pictures cannot be opened, so nobody can compare them. Add them again or send them back.' : 'The pictures are still loading. Wait a moment.'; err.hidden = false; return err.scrollIntoView({ block: 'nearest' }); }
        const r = await sure('Approve this member?', { yes: 'Yes, approve', list: [['Name', s.name], ['Member number', s.number], ['Phone', s.phone], ['ID number', s.fan || s.fin || s.id_number]],
          text: s.matches.length ? 'Look at the possible duplicate first. Another member has the same details.' : '', check: 'I compared the details, the pictures and the signature with the originals.', run: o.approve });
        if (!r) return;
        o.close(); o.done(); finished('Approved', o.after);
      });
      on('asknow', async () => {
        const r = await sure('Ask for approval?', { yes: 'Send the request', text: `${names()} will get a message to check ${s.name}.`, run: () => rpc('ask_member_check', { p_member: s.id, p_send: true }) });
        if (!r) return;
        who = { ...r.result, asked: r.result.asked || new Date().toISOString() }; draw();
        finished('Request sent', [`The message about ${s.name} was sent. They find it under Registration.`]);
      });
      on('back', async () => {
        const r = await sure('Send back to the member?', { yes: 'Send back', red: true, reason: 'The member and the officer who registered the member read this.',
          html: `<div class="as-sub">What must be added again?</div><div class="as-checks">${o.docs.map(([k, l]) => `<label class="as-check"><input type="checkbox" name="doc" value="${esc(k)}"> <span>${esc(l)}</span></label>`).join('')}</div>`,
          run: x => { const d = x.data.getAll('doc'); if (!d.length) throw new Error('Choose what must be added again'); return rpc('return_member_documents', { p_member: s.id, p_docs: d, p_reason: x.note }); } });
        if (!r) return;
        o.close(); o.done(); finished('Sent back', [`The documents of ${s.name} must be added again. You can approve after that.`], { no: true });
      });
    };
    draw(); form.appendChild(bar);
    try { who = await rpc('ask_member_check', { p_member: s.id, p_send: false }); draw(); } catch (_) { /* the bar works without the names */ }
  }
  Object.assign(K, { sure, finished, pic, watchPics, approveBar });
})();
