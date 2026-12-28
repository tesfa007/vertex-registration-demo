// Registration > Check ID: shows the documents, what is missing and possible duplicates before a member is verified. Load after app-access.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, say, rpc, rows, dialog, pill, opts } = K;
  const sb = () => window.vertexSupabase;
  const TYPES = ['Fayda NID', 'Kebele ID', 'Passport', 'Driver’s licence', 'Other'];
  const scanType = t => /fayda|national/i.test(t) ? 'national_id' : /kebele/i.test(t) ? 'kebele_id' : /passport/i.test(t) ? 'passport' : 'other_id';

  /* ---------- the application form of a member ---------- */
  const money = v => /^\d+(\.\d+)?$/.test(v || '') ? 'ETB ' + Number(v).toLocaleString('en-US') : v;
  const list = pairs => { const have = pairs.filter(([, v]) => v); return have.length ? `<div class="as-kv">${have.map(([l, v]) => `<div><span>${l}</span>${esc(v)}</div>`).join('')}</div>` : ''; };
  // Fills the element with what the applicant wrote on the form. Loaded only when a member is opened.
  window.vxApplication = async (id, el) => {
    if (!id || !el) return;
    let m;
    try { [m] = await rows(sb().from('members').select('application, nominee_name, nominee_relationship, nominee_phone, kind, institution').eq('id', id)); }
    catch (x) { el.innerHTML = `<p class="as-sub">The application form could not be loaded: ${esc(x.message)}</p>`; return; }
    if (!m) return;
    if (m.kind !== 'individual') {
      const v = m.institution;
      el.innerHTML = list([['TIN', v.tin], ['Kind of work', v.sector], ['Workers or members', v.workers], ['Email', v.email], ['Position of the contact person', v.contact_role], ['Second person who signs', [v.signatory_name, v.signatory_role].filter(Boolean).join(', ')]]);
      return;
    }
    const a = m.application || {}, both = (...v) => v.filter(Boolean).join(', '), given = v => v === 'Not given' ? '' : v;
    const heirs = a.heirs?.length ? a.heirs : given(m.nominee_name) ? [{ name: m.nominee_name, rel: m.nominee_relationship, phone: given(m.nominee_phone) }] : [];
    const parts = [
      ['Personal', list([['Education', a.edu], ['Marital status', a.mar], ['Workplace', a.work], ['Children', both(a.fam_m && a.fam_m + ' male', a.fam_f && a.fam_f + ' female')], ['ID issued', a.issue], ['ID expires', a.expiry]])],
      ['Address and contact', list([['Kebele', a.kebele], ['House number', a.house], ['Email', a.email], ['P.O. box', a.pobox]])],
      ['Emergency contact', list([['Name', [a.efn, a.efa, a.egf].filter(Boolean).join(' ')], ['Phone', a.ephone], ['Email', a.eemail], ['Address', both(a.ecity, a.eworeda && 'Woreda ' + a.eworeda)]])],
      ['Heirs', list(heirs.map(h => [esc(h.rel || 'Heir'), both(h.name, h.share && h.share + '%', h.phone, h.region, h.woreda && 'Woreda ' + h.woreda)]))],
      ['Asked for at registration', (h => h && h + '<p class="as-sub">This is what the applicant asked for. It does not show that money was received.</p>')(
        list([['Shares', a.purchased], ['Registration fee', money(a.regfee)], ['Monthly savings', money(a.monthly)], ['Payment method', a.paym]]))],
      ['Witnesses and introduction', list([['Witness 1', a.wit1], ['Witness 2', a.wit2], ['Witness 3', a.wit3], ['Introduced by', both(a.intro, a.introno)], ['Heard about us from', both(a.heard, a.heardother)], ['Signed', both(a.signname, a.signdate)]])]
    ].filter(p => p[1]);
    el.innerHTML = `<details class="vx-app"><summary>Application form</summary>${parts.map(([t, h]) => `<h4>${t}</h4>${h}`).join('') || '<p class="as-sub">No application details were recorded for this member.</p>'}</details>`;
  };

  window.vxMemberCheck = async id => {
    let s; const url = {};
    try { s = await rpc('member_check', { p_member: id }); } catch (x) { return say(x.message, true); }
    if (s.kind !== 'individual') return window.vxInstitutionCheck(s);
    const paths = Object.values(s.docs);
    if (paths.length) {
      const { data } = await sb().storage.from('member-docs').createSignedUrls(paths, 600);
      (data || []).forEach(x => { if (x?.signedUrl) url[x.path] = x.signedUrl; });
    }
    // Opened by the app with the first payment: the member is active, and the ID check is still to do.
    const verified = s.status === 'verified' && !s.app_opened, edit = s.can_edit && !verified, ready = !verified && s.can_verify && !s.blocked && !s.missing.length;
    const doc = (k, label) => {
      const p = s.docs[k], u = url[p];
      return `<div><span>${label}</span>${!p ? pill('Missing', 'wait') : u ? `<a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="${label}" style="display:block;max-width:100%;max-height:150px;border-radius:8px;border:1px solid rgba(21,79,75,.2)"></a>` : 'On file, but the picture could not be opened'}</div>`;
    };
    const kv = (l, v) => `<div><span>${l}</span>${esc(v || 'Not recorded')}</div>`;
    const type = TYPES.includes(s.id_type) ? s.id_type : '';
    const notes = [
      s.app_opened ? 'The app opened this member and the savings account with the first payment. Check the ID, photo and signature now.' : '',
      s.missing.length && !verified ? `Still missing: ${s.missing.join(', ')}.` : '',
      !verified && s.blocked ? s.blocked + '.' : '',
      s.changed_by ? `Details were last changed by ${s.changed_by}.` : ''
    ].filter(Boolean);

    dialog(verified ? 'Member details' : 'Check ID', `
      <div class="as-kv">${kv('Name', s.name)}${kv('Member number', s.number)}${kv('Phone', s.phone)}${kv('Date of birth', s.born)}${kv('ID type', s.id_type)}${kv('ID number', s.fan || s.fin || s.id_number)}${kv('Registered by', s.registered_by || 'The customer, or not recorded')}</div>
      <div class="as-kv" style="margin-top:12px">${doc('photo', 'Photo')}${doc('signature', 'Signature')}${doc('scan', 'ID scan')}</div>
      ${s.matches.length ? `<div class="as-notice" data-matches style="margin-top:12px"><b>Possible duplicate</b>${s.matches.map(m => `<div class="as-sub">Same ${esc(m.same.join(', '))}: ${esc(m.name || 'member')} ${esc(m.number || '')}, ${esc(m.branch)}</div>`).join('')}</div>` : ''}
      ${notes.map(n => `<p class="as-sub" data-note>${esc(n)}</p>`).join('')}
      <div data-application></div>
      ${s.can_edit ? '<div class="as-row" style="margin-top:12px"><button type="button" class="as-btn alt" data-details>Change details</button></div>' : ''}
      ${edit ? `<div class="as-form" style="margin-top:12px">
        <label>ID type<select class="pay-input" name="id_type"><option value="">Choose</option>${opts(TYPES.map(t => [t, t]), type)}</select></label>
        <label>ID number<input class="pay-input" name="id_number" maxlength="40" value="${esc(s.fan || s.id_number || '')}"></label>
        <div class="full as-row"><button type="button" class="as-btn alt" data-id>Save ID number</button><button type="button" class="as-btn alt" data-scan>${s.docs.scan ? 'Add a new ID scan' : 'Add ID scan'}</button></div></div>` : ''}
      ${ready ? '<label class="as-check"><input type="checkbox" name="seen" required> <span>I compared the ID, photo and signature with the customer.</span></label>' : ''}`,
    {
      save: ready ? 'Verify member' : undefined,
      onSave: async () => {
        if (s.app_opened) await rpc('confirm_app_member', { p_member: id });
        else await rows(sb().from('members').update({ kyc_status: 'verified' }).eq('id', id).select('id')).then(r => { if (!r.length) throw new Error('You are not allowed to update this member'); });
        say(s.app_opened ? `The ID of ${s.name} is checked` : `${s.name} is verified and ready for account creation`); done();
      },
      onOpen: (form, close) => {
        window.vxApplication(id, form.querySelector('[data-application]'));
        const err = form.querySelector('.as-err'), show = m => { err.textContent = m; err.hidden = false; };
        const details = form.querySelector('[data-details]');
        if (details) details.onclick = () => { close(); window.vxMemberEdit(id); };
        const again = () => { close(); done(); window.vxMemberCheck(id); };
        const idBtn = form.querySelector('[data-id]'), scanBtn = form.querySelector('[data-scan]');
        if (idBtn) idBtn.onclick = async () => {
          const t = form.id_type.value, n = form.id_number.value.trim(), fayda = t === 'Fayda NID', plain = n.replace(/[\s-]/g, '');
          if (!t) return show('Choose the ID type');
          if (fayda ? !/^\d{16}$/.test(plain) : n.length < 3) return show(fayda ? 'The Fayda number (FAN) has 16 digits' : 'Enter the ID number');
          idBtn.disabled = true;
          try {
            const r = await rows(sb().from('members').update(fayda ? { id_type: t, fan: plain, id_number: null } : { id_type: t, id_number: n, fan: null, fin: null }).eq('id', id).select('id'));
            if (!r.length) throw new Error('You are not allowed to update this member');
            say('ID number saved'); again();
          } catch (x) { show(x.message); idBtn.disabled = false; }
        };
        if (scanBtn) scanBtn.onclick = () => {
          const t = form.id_type.value;
          if (!t) return show('Choose the ID type first');
          const f = document.createElement('input');
          f.type = 'file'; f.accept = 'image/jpeg,image/png,image/webp';
          f.onchange = async () => {
            if (!f.files[0]) return;
            scanBtn.disabled = true;
            const r = await window.vertexMemberDocs.upload({ _dbId: id }, scanType(t), f.files[0]);
            if (r.error) { show(r.error.message); scanBtn.disabled = false; } else again();
          };
          f.click();
        };
      }
    });
  };
  const done = () => { window.vertexHydrateMembers?.(); window.vxRefreshBadges?.(); };
})();
