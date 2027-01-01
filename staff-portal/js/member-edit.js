// Change details: the registration data of a person after registration. Load after member-checks.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, say, rpc, rows, dialog, opts } = K;
  const TYPES = ['Fayda NID', 'Kebele ID', 'Passport', 'Driver’s licence', 'Other'];
  const INCOME = ['Salary', 'Own business', 'Farming', 'Daily work', 'Pension', 'Rent', 'Family', 'Money from abroad', 'Other'], DISABILITY = ['None', 'Seeing', 'Hearing', 'Moving', 'Speaking', 'Other'];
  const HEIR = [['name', 'Full name'], ['rel', 'Relationship'], ['share', 'Share %'], ['phone', 'Phone'], ['region', 'Region or sub-city'], ['woreda', 'Woreda']];
  const given = v => v === 'Not given' ? '' : v || '';

  window.vxMemberEdit = async id => {
    let m;
    try { [m] = await rows(window.vertexSupabase.from('members').select('full_name, gender, date_of_birth, phone, occupation, city, subcity, woreda, id_type, id_number, fan, fin, nominee_name, nominee_relationship, nominee_phone, application, kyc_status, updated_at').eq('id', id)); }
    catch (x) { return say(x.message, true); }
    if (!m) return say('You are not allowed to change this member', true);
    const a = m.application || {}, no = m.fan || m.fin || m.id_number || '';
    const heirs = a.heirs?.length ? a.heirs : given(m.nominee_name) ? [{ name: m.nominee_name, rel: m.nominee_relationship, phone: given(m.nominee_phone) }] : [];
    const inp = (k, label, val, more = '') => `<label>${label}<input class="pay-input" name="${k}" maxlength="120" value="${esc(val || '')}" ${more}></label>`;
    const sel = (k, label, list, val) => `<label>${label}<select class="pay-input" name="${k}">${opts([...new Set([...list, val].filter(Boolean))].map(t => [t, t]), val || '', 'Not recorded')}</select></label>`;
    const set = (title, html) => `<fieldset class="full"><legend>${title}</legend><div class="as-form">${html}</div></fieldset>`;
    const heir = (h = {}) => `<div class="as-form" data-heir style="padding-bottom:12px;margin-bottom:12px;border-bottom:1px solid rgba(21,79,75,.12)">${HEIR.map(([k, l]) => `<label>${l}<input class="pay-input" data-k="${k}" maxlength="80" value="${esc(h[k] || '')}" ${k === 'share' ? 'type="number" min="0" max="100" step="0.01"' : ''}></label>`).join('')}<div class="full"><button type="button" class="as-btn alt" data-drop>Remove this heir</button></div></div>`;

    dialog('Change details', `<div class="as-form">
        ${inp('full_name', 'Full name', m.full_name, 'required')}${inp('phone', 'Phone', m.phone, 'required type="tel"')}
        ${sel('gender', 'Sex', ['Female', 'Male'], m.gender)}${inp('date_of_birth', 'Date of birth', String(m.date_of_birth || '').slice(0, 10), 'type="date"')}
        ${sel('id_type', 'ID type', TYPES, m.id_type)}${inp('id_number', 'ID number', no)}
        ${set('Work and family', inp('mother', 'Mother’s full name', a.mother) + inp('occupation', 'Occupation', m.occupation) + inp('work', 'Workplace', a.work) + sel('edu', 'Education', ['No formal education', 'Primary', 'Secondary', 'Diploma', 'Degree', 'Masters or above'], a.edu) + sel('mar', 'Marital status', ['Single', 'Married', 'Divorced', 'Widowed'], a.mar) + inp('income', 'Monthly income (ETB)', a.income, 'type="number" min="0" step="0.01"') + sel('income_src', 'Income comes from', INCOME, a.income_src) + sel('disability', 'Disability (only if the member wants to say)', DISABILITY, a.disability))}
        ${set('Address and contact', inp('city', 'Region or city', given(m.city)) + inp('subcity', 'Sub-city', given(m.subcity)) + inp('woreda', 'Woreda', m.woreda) + inp('kebele', 'Kebele', a.kebele) + inp('house', 'House number', a.house) + inp('email', 'Email', a.email, 'type="email"') + inp('pobox', 'P.O. box', a.pobox))}
        ${set('Emergency contact', inp('efn', 'First name', a.efn) + inp('efa', 'Father’s name', a.efa) + inp('ephone', 'Phone', a.ephone, 'type="tel"') + inp('ecity', 'City or sub-city', a.ecity))}
        <fieldset class="full"><legend>Heirs</legend><div data-heirs>${heirs.map(heir).join('')}</div><button type="button" class="as-btn alt" data-add>Add an heir</button></fieldset>
      </div><p class="as-sub" style="margin-top:12px">${m.kyc_status === 'verified' ? 'After a change of the name, sex, birth date, phone, ID or heirs, another person must check this member again.' : 'Another person checks this member before the details count.'}</p>`,
    {
      save: 'Save details',
      onOpen: f => {
        const box = f.querySelector('[data-heirs]'), add = f.querySelector('[data-add]'), count = () => { add.hidden = box.children.length >= 6; };
        count();
        add.onclick = () => { box.insertAdjacentHTML('beforeend', heir()); count(); box.lastElementChild.querySelector('input').focus(); };
        box.onclick = e => { const b = e.target.closest('[data-drop]'); if (b) { b.closest('[data-heir]').remove(); count(); } };
      },
      onSave: async (f, d) => {
        const list = [...f.querySelectorAll('[data-heir]')].map(r => Object.fromEntries([...r.querySelectorAll('[data-k]')].map(i => [i.dataset.k, i.value.trim()]))).filter(h => Object.values(h).some(Boolean));
        const phone = d.get('phone').trim(), key = s => String(s || '').replace(/\D/g, '').slice(-9);
        if (key(phone) !== key(m.phone) && window.vxPhoneTaken?.(phone) && !confirm('Another member already uses this phone number. Save anyway?')) throw new Error('Nothing was saved');
        const r = await rpc('save_member_details', { p_id: id, p: { ...Object.fromEntries(d), heirs: list, version: m.updated_at } });
        say(r.recheck ? 'Details saved. Another person must now check this member again.' : 'Details saved');
        window.vertexHydrateMembers?.(); window.vxRefreshBadges?.();
      }
    });
  };
})();
