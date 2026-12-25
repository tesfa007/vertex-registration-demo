    // Purge stale app caches on startup but KEEP the Supabase login session (sb-* keys) and this browser's device id
    function vxClearStorage() {
      try {
        const keep = {};
        for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (k && (k.indexOf('sb-') === 0 || k === 'vx-device-id')) keep[k] = localStorage.getItem(k); }
        localStorage.clear(); sessionStorage.clear();
        Object.keys(keep).forEach(k => localStorage.setItem(k, keep[k]));
      } catch (e) { }
    }
    vxClearStorage();

    const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
    const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

    function fld(id, am, en, o = {}) {
      const { r, s = 4, t = 'text', opts, ro, ph = '' } = o;
      const inp = opts
        ? `<select id="${id}" name="${id}" autocomplete="off"><option value="">—</option>${opts.map(x => `<option>${x}</option>`).join('')}</select>`
        : `<input id="${id}" name="${id}" type="${t}" autocomplete="off" ${ro ? 'readonly tabindex="-1"' : ''} ${t === 'number' ? 'min="0" inputmode="decimal"' : ''} placeholder="${ph}">`;
      return `<div class="f${o.sm ? ' sm' : ''}" style="--s:${s}" ${r ? 'data-r="1"' : ''}><label for="${id}"><b>${am}</b>${en}${r ? '<i> *</i>' : ''}</label>${inp}<div class="err"></div></div>`;
    }

    function chips(name, am, en, list, r) {
      return `<div class="f" data-chips="${name}" style="--s:12" ${r ? 'data-r="1"' : ''}><label><b>${am}</b>${en}${r ? '<i> *</i>' : ''}</label><div class="opts">${list.map(([v, a]) => `<label class="opt"><input type="radio" name="${name}" value="${v}"><span>${a} · ${v}</span></label>`).join('')}</div><div class="err"></div></div>`;
    }

    const edu = ['ያልተማረ · No formal education', 'አንደኛ ደረጃ · Primary', 'ሁለተኛ ደረጃ · Secondary', 'ዲፕሎማ · Diploma', 'ዲግሪ · Degree', 'ማስተርስ እና ከዚያ በላይ · Masters or above'];
    const mar = ['ያላገባ/ች · Single', 'ያገባ/ች · Married', 'የተፋታ/ች · Divorced', 'ባል/ሚስት የሞተባት/ባቸው · Widowed'];
    const pay = ['በጥሬ ገንዘብ · Cash', 'ባንክ ማስተላለፍ · Bank transfer', 'ሞባይል ገንዘብ · Mobile money', 'ከደመወዝ · Payroll deduction'];

    $('#g1').innerHTML = fld('fn', 'ስም', 'First name', { r: 1 })
      + fld('fa', 'የአባት ስም', 'Father’s name', { r: 1 })
      + fld('gf', 'የአያት ስም', 'Grandfather’s name', { r: 1 })
      + fld('sex', 'ጾታ', 'Sex', { r: 1, s: 3, opts: ['ወንድ · Male', 'ሴት · Female'] })
      + fld('dob', 'የተወለዱበት ዓ.ም', 'Date of birth', { r: 1, s: 3, t: 'date' })
      + fld('edu', 'የትምህርት ደረጃ', 'Education level', { s: 3, opts: edu })
      + fld('mar', 'የትዳር ሁኔታ', 'Marital status', { s: 3, opts: mar })
      + fld('prof', 'ሙያ / የስራ አይነት', 'Profession / occupation', { s: 6 })
      + fld('work', 'የስራ ድርሻ', 'Workplace / position', { s: 6 })
      + fld('fam_m', 'የቤተሰብ ብዛት · ወንድ', 'Children (M)', { s: 4, t: 'number', sm: 1 })
      + fld('fam_f', 'ሴት', 'Children (F)', { s: 4, t: 'number', sm: 1 })
      + fld('fam_t', 'ጠቅላላ', 'Family total', { s: 4, ro: 1, sm: 1 });

    $('#gid').innerHTML = chips('idtype', 'የመታወቂያ ሰነድ', 'Identity document (Manual channel only)', [
      ['Kebele ID', 'ቀበሌ መታወቂያ'],
      ['Passport', 'ፓስፖርት'],
      ['Driver’s licence', 'መንጃ ፈቃድ'],
      ['Other', 'ሌላ']
    ], 1)
      + fld('idno', 'የመታወቂያ ቁጥር', 'ID number', { r: 1 })
      + fld('issue', 'የተሰጠበት ቀን', 'Issue date', { t: 'date' })
      + fld('expiry', 'የሚያበቃበት ቀን', 'Expiry date', { t: 'date' });

    $('#g2').innerHTML = fld('region', 'ክልል / ከተማ', 'Region / City', { r: 1, s: 3 })
      + fld('subcity', 'ክፍለ ከተማ', 'Sub-city', { s: 3 })
      + fld('woreda', 'ወረዳ', 'Woreda', { s: 2, sm: 1 })
      + fld('kebele', 'ቀበሌ', 'Kebele', { s: 2, sm: 1 })
      + fld('house', 'የቤት ቁጥር', 'House no.', { s: 2 })
      + fld('phone', 'ስልክ ቁጥር', 'Phone number', { r: 1, t: 'tel', ph: '09… / 07…' })
      + fld('email', 'ኢሜይል', 'Email', { t: 'email' })
      + fld('pobox', 'ፖ.ሣ.ቁ', 'P.O. Box');

    $('#g4').innerHTML = fld('efn', 'ስም', 'First name', { r: 1 })
      + fld('efa', 'አባት', 'Father’s name', { r: 1 })
      + fld('egf', 'አያት', 'Grandfather’s name')
      + fld('ecity', 'ከተማ / ክ/ከተማ', 'City / Sub-city', { s: 4 })
      + fld('eworeda', 'ወረዳ', 'Woreda', { s: 2 })
      + fld('ephone', 'ስልክ ቁጥር', 'Phone', { r: 1, s: 3, t: 'tel' })
      + fld('eemail', 'ኢሜል', 'Email', { s: 3, t: 'email' });

    $('#g5').innerHTML = chips('heard', 'ግንዛቤ', 'Source', [
      ['Website', 'ድረ-ገጽ'],
      ['Social media', 'ማህበራዊ ሚዲያ'],
      ['Office', 'ቢሮ'],
      ['Member', 'አባላት'],
      ['Agent', 'ወኪል'],
      ['Other', 'ሌላ']
    ])
      + fld('intro', 'ያስተዋወቀ አባል ስም (ካለ)', 'Introducing member (if any)', { s: 5 })
      + fld('introno', 'የአባል ቁጥር', 'Member no.', { s: 3 })
      + fld('heardother', 'ሌሎች', 'Other', { s: 4 });

    $('#g3').innerHTML = fld('purchased', 'የገዙት የዕጣ ብዛት', 'Shares purchased', { t: 'number' })
      + fld('total', 'የዕጣ ክፍያ (ብር)', 'Shares payment (ETB)', { ro: 1 })
      + fld('regfee', 'የመመዝገቢያ ክፍያ (ብር)', 'Registration fee (ETB)', { t: 'number' })
      + fld('monthly', 'ወርሀዊ ቁጠባ (ብር)', 'Monthly savings (ETB)', { r: 1, t: 'number' })
      + fld('paym', 'የክፍያ ዘዴ', 'Payment method', { r: 1, opts: pay });

    $('#g6').innerHTML = [1, 2, 3].map(i => fld('wit' + i, 'ስም', 'Witness ' + i + ' full name')).join('');
    $('#g7').innerHTML = fld('signname', 'የአመልካች ሙሉ ስም', 'Applicant’s full name (typed signature)', { r: 1, s: 8 })
      + fld('signdate', 'ቀን', 'Date', { s: 4, t: 'date' });
    $('#signdate').value = new Date().toISOString().slice(0, 10);

    /* ===== STEPS LOGIC ===== */
    const names = [
      ['ምዝገባ', 'Identity & Channel'],
      ['አድራሻ', 'Address & Contact'],
      ['ድርሻ', 'Shares & Savings'],
      ['ወራሾች', 'Heirs & Witnesses'],
      ['ማረጋገጫ', 'Declaration']
    ];

    $('#steps').innerHTML = names.map((n, i) => `
  <button type="button" class="dot" data-i="${i}">
    <span class="step-num">${i + 1}</span>
    <span class="step-label">
      <b>${n[0]}</b>
      <small>${n[1]}</small>
    </span>
  </button>
`).join('');

    let cur = 0;
    function go(n) {
      cur = n;
      $$('.step').forEach((s, i) => s.hidden = i !== n);
      $$('.dot').forEach((d, i) => {
        d.classList.toggle('on', i === n);
        d.classList.toggle('done', i < n);
        const numEl = d.querySelector('.step-num');
        if (numEl) {
          numEl.innerHTML = i < n
            ? `<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>`
            : (i + 1);
        }
      });
      $('#prev').hidden = n === 0;
      $('#next').innerHTML = n === 4
        ? `Review & Submit · ገምግም <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-left:6px"><line x1="5" y1="12" x2="19" y2="12"></line><polyline points="12 5 19 12 12 19"></polyline></svg>`
        : `Next Step · ቀጥል <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-left:6px"><line x1="5" y1="12" x2="19" y2="12"></line><polyline points="12 5 19 12 12 19"></polyline></svg>`;
      $('#pg').style.width = (n + 1) * 20 + '%';
      $('#topbarStepTitle').textContent = `Step ${n + 1}: ${names[n][1]}`;
      $('#stepCounterBadge').textContent = `Step ${n + 1} of 5`;
      $('#stepCounterLabel').textContent = names[n][0];
      if (n === 4) syncSignName();
      scrollTo(0, 0);
    }
    $$('.dot').forEach(d => d.onclick = () => { if (+d.dataset.i < cur) go(+d.dataset.i) });
    $('#prev').onclick = () => go(cur - 1);
    $('#next').onclick = () => {
      if (validate(cur)) {
        save();
        cur === 4 ? review() : go(cur + 1);
      }
    };

    /* ===== BEHAVIOURS & CALCULATIONS ===== */
    const chan = () => ($('input[name=channel]:checked') || {}).value;
    $$('input[name=channel]').forEach(r => r.onchange = () => {
      $('#fayda').hidden = chan() !== 'Fayda';
      $('#manual').hidden = chan() !== 'Manual';
      $('#chLbl').textContent = chan() === 'Fayda' ? 'Fayda · በፋይዳ' : 'Manual · በእጅ';
    });

    [['fan', 16], ['fin', 12]].forEach(([id, n]) => $('#' + id).oninput = e => {
      e.target.value = e.target.value.replace(/\D/g, '').slice(0, n).replace(/(\d{4})(?=\d)/g, '$1 ');
    });

    function onPhoto(e) {
      const f = e.target.files[0];
      if (!f) return;
      const u = URL.createObjectURL(f);
      $('#ph').innerHTML = `<img alt="Applicant photo" src="${u}"><input type="file" name="photo" id="photo" accept="image/*">`;
      $('#photo').onchange = onPhoto;
    }
    $('#photo').onchange = onPhoto;

    const num = id => parseFloat($('#' + id)?.value) || 0, fmt = v => v ? v.toLocaleString('en-US') : '';
    function calc() {
      if ($('#fam_t')) $('#fam_t').value = num('fam_m') + num('fam_f') || '';
      const sharePrice = num('price') || Number(window.vxOrg?.share_price) || 500;
      const shPledgedVal = num('pledged') * sharePrice;
      const shPurchasedVal = num('purchased') * sharePrice;
      if ($('#amount')) $('#amount').value = fmt(shPledgedVal);
      if ($('#total')) $('#total').value = fmt(shPurchasedVal);

      const regFeeVal = num('regfee');
      const monthlyVal = num('monthly');
      const grandTotal = shPurchasedVal + regFeeVal + monthlyVal;

      if ($('#total_payment')) $('#total_payment').value = grandTotal;
      if ($('#totalPayFigure')) {
        $('#totalPayFigure').textContent = grandTotal ? grandTotal.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : '0.00';
        $('#bdShares').textContent = shPurchasedVal ? fmt(shPurchasedVal) : '0';
        $('#bdReg').textContent = regFeeVal ? fmt(regFeeVal) : '0';
        $('#bdSavings').textContent = monthlyVal ? fmt(monthlyVal) : '0';
      }
      syncSignName();
    }
    function syncSignName() {
      const full = [$('#fn')?.value, $('#fa')?.value, $('#gf')?.value].filter(Boolean).join(' ');
      const s = $('#signname');
      if (s && (!s.value || s.dataset.auto !== '0')) {
        s.value = full;
        s.dataset.auto = '1';
      }
    }
    function printDoc() {
      window.scrollTo(0, 0);
      setTimeout(() => window.print(), 50);
    }
    $('#signname')?.addEventListener('input', () => {
      if ($('#signname')) $('#signname').dataset.auto = '0';
    });
    $('#frm').addEventListener('input', () => { calc(); tally(); save(); });
    $('#frm').addEventListener('change', () => { calc(); save(); });

    /* ===== HEIRS MANAGEMENT ===== */
    function addHeir(v = {}) {
      if ($$('.hr').length >= 6) return;
      const r = document.createElement('div');
      r.className = 'hr';
      const k = [
        ['name', 'ሙሉ ስም · Full name'],
        ['rel', 'ዝምድና · Relationship'],
        ['share', 'ድርሻ % · Share %', 'number'],
        ['region', 'አድራሻ · Region / Sub-city'],
        ['woreda', 'ወረዳ · Woreda'],
        ['phone', 'ስልክ · Phone', 'tel']
      ];
      r.innerHTML = k.map(([a, p, t]) => `<input data-k="${a}" type="${t || 'text'}" autocomplete="off" placeholder="${p}" aria-label="${p}" ${a === 'share' ? 'min="1" max="100"' : ''} value="${esc(v[a])}">`).join('')
        + '<button type="button" class="x" aria-label="Remove heir"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><line x1="18" y1="6" x2="6" y2="18"></line><line x1="6" y1="6" x2="18" y2="18"></line></svg></button>';
      r.querySelector('.x').onclick = () => {
        if ($$('.hr').length > 1) {
          r.remove();
          tally();
          save();
        }
      };
      $('#heirs').appendChild(r);
      $('#addH').hidden = $$('.hr').length >= 6;
    }
    $('#addH').onclick = () => addHeir();

    function tally() {
      const t = $$('.hr [data-k=share]').reduce((a, i) => a + (parseFloat(i.value) || 0), 0);
      $('#tot').textContent = t + ' %';
      $('#tot').classList.toggle('ok', t === 100);
      $('#addH').hidden = $$('.hr').length >= 6;
      return t;
    }

    /* ===== VALIDATION ===== */
    function validate(n) {
      let first = null;
      $$('#s' + n + ' .f').forEach(f => {
        f.classList.remove('bad');
        if (f.closest('[hidden]')) return;
        const i = f.querySelector('input:not([type=radio]),select'),
          v = i ? (i.type === 'checkbox' ? (i.checked ? '1' : '') : i.value.trim()) : '';
        let m = '';
        if (f.dataset.r && (f.dataset.chips ? !f.querySelector('input:checked') : !v)) {
          m = 'Required · ያስፈልጋል';
        } else if (v && i) {
          const id = i.id, d = v.replace(/\D/g, '');
          if ((id === 'phone' || id === 'ephone') && !/^(\+251|0)?[79]\d{8}$/.test(v.replace(/[\s-]/g, '')))
            m = 'Enter a valid Ethiopian number · ትክክለኛ ስልክ ያስገቡ';
          if (i.type === 'email' && !/^\S+@\S+\.\S+$/.test(v))
            m = 'Invalid email address';
          if (id === 'dob' && new Date(v) > new Date())
            m = 'Date can’t be in the future';
          if (id === 'expiry' && $('#issue').value && v < $('#issue').value)
            m = 'Expiry must be after the issue date';
          if (id === 'fan' && d.length !== 16)
            m = 'FAN must be 16 digits';
          if (id === 'fin' && d.length !== 12)
            m = 'FIN must be 12 digits';
        }
        if (m) {
          f.classList.add('bad');
          f.querySelector('.err').textContent = m;
          first = first || f;
        }
      });

      if (n === 0 && chan() === 'Fayda' && !$('#fan').value && !$('#fin').value) {
        const f = $('#fan').closest('.f');
        f.classList.add('bad');
        f.querySelector('.err').textContent = 'Enter your FAN or FIN';
        first = first || f;
      }

      if (n === 3) {
        let m = '';
        const rows = $$('.hr');
        if (rows.some(r => !r.querySelector('[data-k=name]').value.trim() || !r.querySelector('[data-k=rel]').value.trim() || !(parseFloat(r.querySelector('[data-k=share]').value) > 0)))
          m = 'Each heir needs a name, relationship and share · ስም፣ ዝምድና እና ድርሻ ያስፈልጋል';
        else if (tally() !== 100)
          m = 'Total share must equal 100 % · ጠቅላላ ድርሻ 100% መሆን አለበት';
        $('#hErr').textContent = m;
        $('#hErr').classList.toggle('show', !!m);
        if (m) first = first || $('#hErr');
      }

      if (first) first.scrollIntoView({ block: 'center', behavior: 'smooth' });
      return !first;
    }

    /* ===== DATA, DRAFT, REVIEW ===== */
    function collect() {
      const d = {};
      $$('[name]').forEach(e => {
        if (e.type === 'radio') {
          if (e.checked) d[e.name] = e.value;
        } else if (e.type === 'checkbox') {
          d[e.name] = e.checked;
        } else if (e.type === 'file') {
          d[e.name] = e.files[0] ? e.files[0].name : '';
        } else {
          d[e.name] = e.value;
        }
      });
      d.faydaVerified = !!window.__fyOk;
      d.heirs = $$('.hr').map(r => Object.fromEntries([...r.querySelectorAll('input')].map(i => [i.dataset.k, i.value])));
      return d;
    }

    function save() {
      // Caching strictly disabled: never persist user data or numbers across refreshes
    }

    function restore() {
      // Caching strictly disabled: never persist user data or numbers across refreshes
    }

    function resetAllData() {
      vxClearStorage();
      $$('input').forEach(i => {
        if (i.type === 'radio') {
          i.checked = (i.name === 'channel' && i.value === 'Fayda');
        } else if (i.type === 'checkbox') {
          i.checked = false;
        } else if (i.id === 'signdate') {
          i.value = new Date().toISOString().slice(0, 10);
        } else if (i.id === 'total_payment') {
          i.value = '0';
        } else {
          i.value = '';
        }
      });
      $$('select').forEach(s => s.selectedIndex = 0);
      $('#heirs').innerHTML = '';
      addHeir();
      if (typeof fyUnlock === 'function') fyUnlock();
      const fyB = $('#fyBox');
      if (fyB) fyB.hidden = true;
      calc();
      tally();
    }

    function review() {
      const d = collect();

      // Ensure typed signature strictly matches applicant full name (both names identical)
      const fullName = [d.fn, d.fa, d.gf].filter(Boolean).join(' ');
      if (fullName) {
        d.signname = fullName;
        const signInput = $('#signname');
        if (signInput) signInput.value = fullName;
      }

      const secs = [
        `<h3>የምዝገባ ዘዴ · Channel</h3><dl class="data-grid"><div class="grid-item"><dt>የምዝገባ ዘዴ · Channel</dt><dd>${esc(d.channel)}</dd></div></dl>`
      ];

      $$('#frm .card').forEach(c => {
        if (c.closest('[hidden]') && !c.closest('.step')) return;
        const t = c.querySelector('.sh')?.textContent.trim(), rows = [];
        c.querySelectorAll('.f').forEach(f => {
          if (f.closest('[hidden]') && !f.closest('.step')) return;
          if (f.querySelector('.ck') || f.closest('[hidden]:not(.step)')) return;
          const l = f.querySelector('label');
          if (!l) return;
          const bText = l.querySelector('b')?.textContent.trim() || '';
          const enText = [...l.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent.trim()).filter(Boolean).join(' ');
          const cleanLabel = bText && enText ? `${bText} · ${enText}` : l.textContent.replace(/\s*\*$/, '').trim();
          const ch = f.querySelector('input:checked'),
            i = f.querySelector('input:not([type=radio]):not([type=file]),select');
          let v = ch ? ch.value : (i ? i.value : '');
          if (i && i.id === 'signname' && fullName) {
            v = fullName;
          }
          if (v && cleanLabel) rows.push([cleanLabel, v]);
        });

        // In Shares & Savings, add Total Initial Payable
        if (t && (t.includes('የአባልነት ድርሻ') || t.toLowerCase().includes('shares'))) {
          const shVal = (parseFloat((d.purchased || '').replace(/,/g, '')) || 0) * (parseFloat((d.price || '').replace(/,/g, '')) || 0);
          const rfVal = parseFloat((d.regfee || '').replace(/,/g, '')) || 0;
          const moVal = parseFloat((d.monthly || '').replace(/,/g, '')) || 0;
          const grandTotal = shVal + rfVal + moVal;
          if (grandTotal > 0) {
            rows.push(['ጠቅላላ የመጀመሪያ ክፍያ · Total Initial Payable', 'ETB ' + grandTotal.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })]);
          }
        }

        if (rows.length) {
          secs.push(`<h3>${esc(t)}</h3><dl class="data-grid">${rows.map(r => `<div class="grid-item"><dt>${esc(r[0])}</dt><dd>${esc(r[1])}</dd></div>`).join('')}</dl>`);
        }
      });

      if (d.heirs && d.heirs.length) {
        secs.push(`<h3>ወራሾች · Heirs (${tally()} %)</h3><dl class="data-grid">${d.heirs.map(h => `<div class="grid-item"><dt>${esc(h.name)} · ${esc(h.rel)}</dt><dd>${esc(h.share)} % — ${esc([h.region, h.woreda, h.phone].filter(Boolean).join(', '))}</dd></div>`).join('')}</dl>`);
      }

      view('rev');
      $('#topbarStepTitle').textContent = 'Review & Submit · ማጠቃለያ';
      $('#stepCounterBadge').textContent = 'Review';
      $('#stepCounterLabel').textContent = 'ማጠቃለያ';
      $('#pg').style.width = '100%';
      const r = $('#rev');
      r.innerHTML = `
    <div class="card" style="animation:viewIn 0.35s ease">
      <div style="display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid rgba(21, 79, 75, 0.08);padding-bottom:16px;margin-bottom:18px;flex-wrap:wrap;gap:14px">
        <img src="assets/logo-transparent.png" alt="Vertex SACCO" style="height:44px;max-width:180px;object-fit:contain">
        <div style="text-align:right">
          <div style="font-weight:800;color:var(--pri);font-size:16px">የአባልነት ማመልከቻ ማጠቃለያ</div>
          <div style="font-size:12.5px;color:var(--mut)">Membership Application Summary · VSC-CBS-01 / 02</div>
        </div>
      </div>
      <div class="ok-box noprint">
        <b>Review your application · ማመልከቻዎን ይገምግሙ</b><br>
        <span style="color:var(--mut);font-size:13px">Please check all details carefully before submitting to CBS.</span>
      </div>
      ${secs.join('')}
      <div class="print-only print-sign-grid">
        <div class="print-sign-cell">
          <div class="sign-line"></div>
          <div class="sign-title">የአመልካች ፊርማ · Applicant Signature</div>
        </div>
        <div class="print-sign-cell">
          <div class="sign-line"></div>
          <div class="sign-title">ያረጋገጠው ባለሙያ · Verified Officer<br><small style="font-size:9.5pt;font-weight:600;color:#154F4B">${esc(staffOfficer.name)} · ${esc(staffOfficer.branch)}</small></div>
        </div>
        <div class="print-sign-cell">
          <div class="sign-line"></div>
          <div class="sign-title">ማህተም እና ቀን · Official Stamp &amp; Date</div>
        </div>
      </div>
      <details class="noprint" style="margin-top:20px">
        <summary style="cursor:pointer;font-weight:700;color:var(--mut);font-size:13px">Application data (JSON for CBS)</summary>
        <textarea readonly rows="8" style="margin-top:8px">${esc(JSON.stringify(d, null, 2))}</textarea>
      </details>
    </div>
    <div class="nav noprint" style="position:static;max-width:100%;margin-top:16px;border-radius:var(--radius-lg)">
      <button class="btn s" id="edit"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-right:6px"><line x1="19" y1="12" x2="5" y2="12"></line><polyline points="12 19 5 12 12 5"></polyline></svg>Edit Form · አስተካክል</button>
      <button class="btn s" onclick="printDoc()"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-right:6px"><polyline points="6 9 6 2 18 2 18 9"/><path d="M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2"/><rect x="6" y="14" width="12" height="8"/></svg>Print / Save PDF</button>
      <button class="btn p" id="sub">Submit Application · አስገባ <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-left:6px"><polyline points="20 6 9 17 4 12"/></svg></button>
    </div>
  `;

      $('#edit').onclick = () => {
        view('main');
        go(0);
      };

      $('#sub').onclick = async () => {
        const btn = $('#sub');
        btn.disabled = true;
        const saved = await submitApplication(d).catch(e => { showModuleNotice(e.message); return null; });
        btn.disabled = false;
        // Stay on the review page when the database did not accept the member.
        if (!saved) return;
        $('#topbarStepTitle').textContent = 'Confirmation · ማረጋገጫ';
        $('#stepCounterBadge').textContent = 'Complete';
        $('#stepCounterLabel').textContent = 'ተጠናቋል';
        $('#pg').style.width = '100%';
        const refCode = saved.member_number;
        const shValReceipt = (parseFloat((d.purchased || '').replace(/,/g, '')) || 0) * (parseFloat((d.price || '').replace(/,/g, '')) || 0);
        const rfValReceipt = parseFloat((d.regfee || '').replace(/,/g, '')) || 0;
        const moValReceipt = parseFloat((d.monthly || '').replace(/,/g, '')) || 0;
        const totalReceipt = shValReceipt + rfValReceipt + moValReceipt;
        r.innerHTML = `
      <div class="success-wrap">
        <div class="success-hero">
          <div class="success-icon-badge">
            <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">
              <polyline points="20 6 9 17 4 12"></polyline>
            </svg>
          </div>
          <h2 class="success-title">Application Received</h2>
          <div class="success-amharic">ማመልከቻዎ በተሳካ ሁኔታ ደርሷል</div>
          <p class="success-desc">
            <b>${esc([d.fn, d.fa, d.gf].filter(Boolean).join(' '))}</b> is saved as a pending member. The ID documents still have to be checked.
          </p>
        </div>

        <div class="receipt-card">
          <div class="receipt-header">
            <div>
              <div class="receipt-eyebrow">Registration slip · የምዝገባ ማረጋገጫ</div>
              <div class="receipt-ref">
                <span class="receipt-ref-label">Member ID:</span>
                <span class="receipt-ref-val">${esc(refCode)}</span>
              </div>
            </div>
            <img src="assets/logo-transparent.png" alt="Vertex SACCO" class="receipt-brand-logo">
          </div>

          <div class="receipt-grid">
            <div class="receipt-item">
              <span class="receipt-k">Applicant Name · የአመልካች ስም</span>
              <span class="receipt-v">${esc([d.fn, d.fa, d.gf].filter(Boolean).join(' '))}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Phone Number · ስልክ ቁጥር</span>
              <span class="receipt-v">${esc(d.phone)}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Amount written on the form · የመክፈያ ድምር</span>
              <span class="receipt-v" style="font-family:'Space Grotesk',monospace;font-size:14px;color:var(--pri)">ETB ${totalReceipt.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Channel · ዘዴ</span>
              <span class="receipt-v">${d.channel === 'Fayda' ? 'Fayda National ID' : 'Manual Document Verification'}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Branch &amp; Desk Officer · ቅርንጫፍ</span>
              <span class="receipt-v">${esc(staffOfficer.branch)} · ${esc(staffOfficer.name)}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Status · ሁኔታ</span>
              <span class="receipt-status">
                <span class="status-indicator"></span>
                <span>Pending check · በሂደት ላይ</span>
              </span>
            </div>
          </div>

          <div class="receipt-notice">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="notice-icon"><circle cx="12" cy="12" r="10"></circle><line x1="12" y1="16" x2="12" y2="12"></line><line x1="12" y1="8" x2="12.01" y2="8"></line></svg>
            <span>Please bring 2 passport photos to the branch for the passbook.</span>
          </div>

          <div class="print-only print-sign-grid" style="margin-top:14pt">
            <div class="print-sign-cell">
              <div class="sign-line"></div>
              <div class="sign-title">የአመልካች ፊርማ · Applicant Signature</div>
            </div>
            <div class="print-sign-cell">
              <div class="sign-line"></div>
              <div class="sign-title">ያረጋገጠው ባለሙያ · Verified Officer<br><small style="font-size:9.5pt;font-weight:600;color:#154F4B">${esc(staffOfficer.name)} · ${esc(staffOfficer.branch)}</small></div>
            </div>
            <div class="print-sign-cell">
              <div class="sign-line"></div>
              <div class="sign-title">ማህተም እና ቀን · Official Stamp &amp; Date</div>
            </div>
          </div>
        </div>

        <div class="success-actions noprint">
          <button class="btn s" onclick="printDoc()"><svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:6px"><polyline points="6 9 6 2 18 2 18 9"/><path d="M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2"/><rect x="6" y="14" width="12" height="8"/></svg>Print Receipt · ቅጂ አትም</button>
          <button class="btn p" onclick="resetAllData(); location.reload()"><svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:6px"><path d="M12 5v14M5 12h14"/></svg>New Registration · አዲስ ምዝገባ</button>
        </div>
      </div>
    `;
        vxClearStorage();
        scrollTo(0, 0);
      };
      scrollTo(0, 0);
    }

    /* Connect this to your CBS / backend endpoint */
    async function submitApplication() {
      throw new Error('Sign in first. Nothing was saved.');
    }

    /* ===== FLOW: LOGIN → CHANNEL → DETAILS → REVIEW ===== */

    const views = ['login', 'dashboard', 'regHub', 'mod-accounts', 'mod-shares', 'settingsConfig', 'financeView', 'paymentView', 'loanView', 'auditView', 'reportsView', 'adminView', 'searchView', 'pick', 'main', 'rev'];
    let currentView = 'login';
    const viewHistory = [];
    function view(v, skipHist) {
      if (!skipHist && currentView && currentView !== v && currentView !== 'login') {
        viewHistory.push(currentView);
      }
      currentView = v;
      views.forEach(x => {
        const el = $('#' + x);
        if (el) el.hidden = (x !== v);
      });
      const isAuth = (v === 'login');
      document.body.classList.toggle('auth-mode', isAuth);
      document.body.classList.toggle('cbs-wide-mode', v === 'dashboard' || v === 'regHub' || v === 'settingsConfig' || v === 'financeView' || v === 'paymentView' || v === 'loanView' || v === 'auditView' || v === 'reportsView' || v === 'adminView' || v === 'searchView');

      const cbsNav = $('#cbsGlobalNav');
      if (cbsNav) {
        cbsNav.hidden = isAuth;
        cbsNav.classList.remove('open');
      }

      // Keep single unified left CBS sidebar; hide duplicate appSidebar when CBS side nav is shown
      $('#appSidebar').hidden = true;
      $('#appTopbar').hidden = (v !== 'main');
      $('#nav').hidden = (v !== 'main');

      // Update CBS Global Navigation active tab state
      const navDash = $('#cbsNavDashboard'),
        navReg = $('#cbsNavRegistration'),
        navSet = $('#cbsNavSettingsConfig'),
        navFin = $('#cbsNavFinance'),
        navPay = $('#cbsNavPayment'),
        navLoan = $('#cbsNavLoan'),
        navAudit = $('#cbsNavAudit'),
        navReports = $('#cbsNavReports'),
        navAdmin = $('#cbsNavAdmin'),
        navSearch = $('#cbsNavSearch');
      if (navDash) navDash.classList.toggle('active', v === 'dashboard');
      if (navReg) navReg.classList.toggle('active', v === 'regHub' || v === 'pick' || v === 'main' || v === 'rev');
      if (navSet) navSet.classList.toggle('active', v === 'settingsConfig');
      if (navFin) navFin.classList.toggle('active', v === 'financeView');
      if (navPay) navPay.classList.toggle('active', v === 'paymentView');
      if (navLoan) navLoan.classList.toggle('active', v === 'loanView');
      if (navAudit) navAudit.classList.toggle('active', v === 'auditView');
      if (navReports) navReports.classList.toggle('active', v === 'reportsView');
      if (navAdmin) navAdmin.classList.toggle('active', v === 'adminView');
      if (navSearch) navSearch.classList.toggle('active', v === 'searchView');

      scrollTo(0, 0);
    }

    function navTo(target) {
      if (target === 'dashboard') {
        view('dashboard');
      } else if (target === 'regHub') {
        view('regHub');
        openRegModule(currentRegModule || 'query');
      } else if (target === 'settingsConfig') {
        view('settingsConfig');
      } else if (target === 'financeView') {
        view('financeView');
        if (typeof renderAllFinanceModules === 'function') renderAllFinanceModules();
      } else if (target === 'paymentView') {
        view('paymentView');
        renderPayTables();
      } else if (target === 'loanView') {
        view('loanView');
        renderLoanTables();
      } else if (target === 'auditView') {
        view('auditView');
        if (typeof openAuditTab === 'function') openAuditTab('overview');
      } else if (target === 'reportsView') {
        view('reportsView');
        if (typeof openRepTab === 'function') openRepTab('finRep');
      } else if (target === 'adminView') {
        view('adminView');
        renderAdminStaff();
      } else if (target === 'searchView') {
        view('searchView');
        runGlobalCbsSearch();
      } else if (target === 'pick' || target === 'reg' || target === 'registration') {
        view('pick');
      }
    }

    function goBackView() {
      if (currentView === 'main' && typeof cur === 'number' && cur > 0) {
        go(cur - 1);
        return;
      }
      let prev = viewHistory.pop();
      while (prev && prev === currentView) {
        prev = viewHistory.pop();
      }
      if (!prev) {
        prev = currentView === 'pick' ? 'regHub' : 'dashboard';
      }
      if (typeof navTo === 'function') {
        navTo(prev);
        viewHistory.pop();
      } else {
        view(prev, true);
      }
    }

    let currentRegModule = 'query';
    let currentRegQuery = '';
    const REG_CUSTOMERS = [];

    const REG_META = {
      query: ['Query Customers', 'Search across all Vertex SACCO members by Name, Phone, Member ID, or Fayda FAN'],
      all: ['All Customers', 'Complete Vertex SACCO customer directory across branch & mobile channels'],
      pending: ['Pending Customers', 'Applications awaiting final branch officer approval'],
      verified: ['Verified Customers', 'Fully verified SACCO members with cleared KYC'],
      empty_photo: ['Empty Photo Customers', 'Members missing profile/passport photograph'],
      no_sig: ['Customers without Signature', 'Members missing legal signature capture'],
      kyc_waiting: ['KYC Waiting Customers', 'Members awaiting Fayda NID or Kebele document verification']
    };

    function openRegModule(mod, btnEl) {
      currentRegModule = mod;
      document.querySelectorAll('#regHubGrid .reg-hub-tile[data-reg-mod]').forEach(t => {
        t.classList.toggle('active', t.getAttribute('data-reg-mod') === mod);
      });
      if (btnEl) btnEl.classList.add('active');

      const tPane = $('#regHubTablePane'), oPane = $('#regHubOpsPane'), iPane = $('#regHubImportPane');
      if (tPane) tPane.hidden = (mod === 'operations' || mod === 'import_phone');
      if (oPane) oPane.hidden = (mod !== 'operations');
      if (iPane) iPane.hidden = (mod !== 'import_phone');

      if (mod !== 'operations' && mod !== 'import_phone') {
        const meta = REG_META[mod] || REG_META.query;
        if ($('#regHubPanelTitle')) $('#regHubPanelTitle').textContent = meta[0];
        if ($('#regHubPanelSub')) $('#regHubPanelSub').textContent = meta[1];
        renderRegCustomerTable();
      }
    }

    function handleRegQuery(val) {
      currentRegQuery = (val || '').trim().toLowerCase();
      renderRegCustomerTable();
    }

    function renderRegCustomerTable() {
      const tbody = $('#regHubTbody');
      if (!tbody) return;
      let list = REG_CUSTOMERS.filter(c => {
        if (currentRegModule === 'pending' && c.status !== 'pending') return false;
        if (currentRegModule === 'verified' && c.status !== 'verified') return false;
        if (currentRegModule === 'empty_photo' && c.hasPhoto) return false;
        if (currentRegModule === 'no_sig' && c.hasSig) return false;
        if (currentRegModule === 'kyc_waiting' && c.status !== 'kyc_waiting') return false;
        if (currentRegQuery) {
          const hay = `${c.name} ${c.id} ${c.phone} ${c.fan}`.toLowerCase();
          if (!hay.includes(currentRegQuery)) return false;
        }
        return true;
      });

      if (!list.length) {
        tbody.innerHTML = `<tr><td colspan="7" style="text-align:center;padding:24px;color:var(--mut)">No matching customers found.</td></tr>`;
        return;
      }

      tbody.innerHTML = list.map(c => {
        const photoPill = c.hasPhoto
          ? `<span class="dash-status-pill ok">Uploaded</span>`
          : `<span class="dash-status-pill review">Missing</span>`;
        const sigPill = c.hasSig
          ? `<span class="dash-status-pill ok">Signed</span>`
          : `<span class="dash-status-pill review">Missing</span>`;
        const kycPill = c.status === 'verified'
          ? `<span class="dash-status-pill ok">${c.kyc}</span>`
          : `<span class="dash-status-pill review">${c.kyc}</span>`;
        let actionLabel = 'Inspect';
        if (!c.hasPhoto) actionLabel = 'Add Photo';
        else if (!c.hasSig) actionLabel = 'Capture Sign';
        else if (c.status !== 'verified') actionLabel = 'Verify KYC';

        return `
          <tr>
            <td><b>${esc(c.name)}</b></td>
            <td><span class="cbs-code-chip">${esc(c.id)}</span></td>
            <td><div style="font-weight:700">${esc(c.phone)}</div><div style="font-size:11px;color:var(--mut)">${esc(c.fan)}</div></td>
            <td>${photoPill}</td>
            <td>${sigPill}</td>
            <td>${kycPill}</td>
            <td style="text-align:right"><button type="button" class="btn-table-action" onclick="quickFixCustomer('${esc(c.id)}')">${actionLabel}</button></td>
          </tr>
        `;
      }).join('');
    }

    function loadPhoneCsv(input) {
      const file = input.files && input.files[0];
      if (!file) return;
      const reader = new FileReader();
      reader.onload = e => {
        const area = $('#importPhonesText');
        if (area) area.value = e.target.result;
      };
      reader.readAsText(file);
    }

    /* ===== PAYMENT OPERATIONS (11 MODULES) ===== */
    const PAY_TRXNS = [];

    const PAY_PANES = {
      overview: 'payPaneOverview',
      dop: 'payPaneDop',
      deposit: 'payPaneDeposit',
      withdraw: 'payPaneWithdraw',
      backdate: 'payPaneBackdate',
      transfer: 'payPaneTransfer',
      claims: 'payPaneClaims',
      mass: 'payPaneMass',
      trxns: 'payPaneTrxns',
      authorize: 'payPaneAuthorize',
      pending: 'payPanePending'
    };

    function openPayTab(tab, btn) {
      document.querySelectorAll('#paySubNav .pay-sub-btn').forEach(b => {
        b.classList.toggle('active', b.getAttribute('data-pay-tab') === tab);
      });
      if (btn) btn.classList.add('active');
      Object.entries(PAY_PANES).forEach(([k, id]) => {
        const el = $('#' + id);
        if (el) el.hidden = (k !== tab);
      });
      resetWdApproval();
      renderPayTables();
    }

    const activeLookups = {};

    function resetWdApproval() {
      const box = $('#wdApprovalBox');
      const btn = $('#btnWdRequest');
      if (box) box.hidden = true;
      if (btn) btn.hidden = false;
    }

    let pendingWdTrxn = null;

    function resetWdBtn() {
      pendingWdTrxn = null;
      const btn = $('#btnWdRequest');
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'REQUEST AUTHORIZATION';
        btn.style.background = '';
        btn.style.color = '';
        btn.onclick = requestWithdrawApproval;
      }
    }

    function printAuthorizedWd() {
      if (pendingWdTrxn) showPayReceipt(pendingWdTrxn);
      resetWdBtn();
    }

    function requestWithdrawApproval() {
      const custObj = activeLookups.wdAcctPreview;
      if (!custObj) {
        showModuleNotice('Please enter Account Number and click Lookup first');
        return;
      }
      submitPayAction('Withdraw', false);
    }

    

    function showPayReceipt(r) {
      const m = $('#cbsReceiptModal');
      if (!m) return;
      $('#recTrxnRef').textContent = r.ref;
      $('#recTrxnType').textContent = r.type;
      $('#recTrxnMember').textContent = r.member;
      $('#recTrxnChannel').textContent = r.ch;
      $('#recTrxnDate').textContent = new Date().toLocaleString();
      $('#recPrevBal').textContent = 'ETB ' + (r.prevBal || 0).toLocaleString() + '.00';
      $('#recNewBal').textContent = 'ETB ' + (r.newBal || 0).toLocaleString() + '.00';
      $('#recTrxnAmt').textContent = 'ETB ' + (r.amt || 0).toLocaleString() + '.00';
      $('#recTeller').textContent = staffOfficer.name;
      const pill = $('#recStatusPill');
      if (pill) {
        pill.textContent = r.status.toUpperCase();
        pill.className = 'dash-status-pill ' + (r.status === 'Completed' ? 'ok' : 'review');
      }
      m.hidden = false;
    }

    

    

    const PAY_CATEGORIES = [
      ['All Transactions', 'Everything recorded for the branch', ''],
      ['Deposits', 'Money paid into savings accounts', 'Deposit'],
      ['Withdrawals', 'Money paid out, approved by a second person', 'Withdraw'],
      ['Transfers', 'Between two member accounts', 'Transfer'],
      ['Share Purchases', 'Shares paid from a savings account', 'Share Purchase'],
      ['Loan Payouts', 'Approved loans paid to the member', 'Loan Disbursement'],
      ['Loan Repayments', 'Loan money paid back', 'Loan Repayment'],
      ['Fees', 'Charges taken from an account', 'Fee']
    ];
    const accNos = c => (c.accounts || []).map(a => a.no).filter(Boolean);
    const etbOrText = v => typeof v === 'number' ? 'ETB ' + v.toLocaleString() : (v || 'ETB 0');

    

    function matchPayCustomer(c, q, mode) {
      const acc = accNos(c).join(' ').toLowerCase();
      const id = (c.id || '').toLowerCase();
      const name = (c.name || '').toLowerCase();
      const phone = (c.phone || '').toLowerCase();
      const fan = (c.fan || '').toLowerCase();
      if (mode === 'account') return id.includes(q) || acc.includes(q);
      if (mode === 'name') return name.includes(q);
      if (mode === 'phone') return phone.includes(q);
      if (mode === 'fan') return fan.includes(q);
      return id.includes(q) || acc.includes(q) || name.includes(q) || phone.includes(q) || fan.includes(q);
    }

    function updatePaySearchPlaceholder(inputId, modeId) {
      const inp = $('#' + inputId);
      const mode = $('#' + modeId)?.value || 'all';
      if (!inp) return;
      const placeholders = {
        all: 'Search by Acc No, Name, Phone, or Fayda...',
        account: 'Enter Account No or Member ID...',
        name: 'Enter Customer Name...',
        phone: 'Enter Phone Number...',
        fan: 'Enter Fayda / NID...'
      };
      inp.placeholder = placeholders[mode] || placeholders.all;
    }

    function selectPaySearchResult(inputId, previewId, resultsId, memberId) {
      const inp = $('#' + inputId);
      const resBox = $('#' + resultsId);
      if (inp) inp.value = memberId;
      if (resBox) resBox.classList.remove('open');
      lookupPayAccount(inputId, previewId, null, resultsId);
    }

    function liveSearchPayAccount(inputId, previewId, modeId, resultsId) {
      const q = ($('#' + inputId)?.value || '').trim().toLowerCase();
      const mode = $('#' + modeId)?.value || 'all';
      const resBox = $('#' + resultsId);
      if (!resBox) return;
      if (!q) {
        resBox.classList.remove('open');
        resBox.innerHTML = '';
        return;
      }
      const matches = REG_CUSTOMERS.filter(c => matchPayCustomer(c, q, mode)).slice(0, 8);
      if (!matches.length) {
        resBox.innerHTML = `<div style="padding:10px 12px;font-size:12px;color:var(--mut);text-align:center">No matching customer for <b>"${esc(q)}"</b></div>`;
        resBox.classList.add('open');
        return;
      }
      resBox.innerHTML = matches.map(c => {
        const accNum = accNos(c)[0] || 'No account';
        const bal = etbOrText(c.totalBalance);
        return `<div class="pay-search-item" onclick="selectPaySearchResult('${inputId}','${previewId}','${resultsId}','${esc(c.id)}')">
          <div class="pay-search-item-main">
            <div class="pay-search-item-name">${esc(c.name)}</div>
            <div class="pay-search-item-meta">${esc(c.id)} &bull; ${esc(accNum)} &bull; ${esc(c.phone)} &bull; ${esc(c.fan || '')}</div>
          </div>
          <div class="pay-search-item-bal">${esc(bal)}</div>
        </div>`;
      }).join('');
      resBox.classList.add('open');
    }

    document.addEventListener('click', function(e) {
      if (!e.target.closest('.pay-search-wrap')) {
        document.querySelectorAll('.pay-search-results.open').forEach(el => el.classList.remove('open'));
      }
    });

    function lookupPayAccount(inputId, previewId, modeId, resultsId) {
      const q = ($('#' + inputId)?.value || '').trim().toLowerCase();
      const mode = modeId ? ($('#' + modeId)?.value || 'all') : 'all';
      if (resultsId) {
        const resBox = $('#' + resultsId);
        if (resBox) resBox.classList.remove('open');
      }
      const box = $('#' + previewId);
      if (!box) return;

      if (!q) {
        delete activeLookups[previewId];
        box.innerHTML = `<div style="text-align:center;padding:28px 20px;color:var(--mut)">
          <div style="font-size:36px;margin-bottom:10px;opacity:0.4">&#128269;</div>
          <div style="font-weight:800;color:var(--pri);font-size:14px;margin-bottom:4px">Member Lookup</div>
          <div style="font-size:12px;line-height:1.6">Search by Account No, Name, Phone, or Fayda ID</div>
        </div>`;
        return;
      }

      const found = REG_CUSTOMERS.find(c => matchPayCustomer(c, q, mode));

      if (!found) {
        delete activeLookups[previewId];
        box.innerHTML = `<div style="text-align:center;padding:24px 16px">
          <div style="font-size:32px;margin-bottom:8px">&#10060;</div>
          <div style="font-weight:800;color:#DC2626;margin-bottom:4px;font-size:14px">Account Not Found</div>
          <div style="font-size:12px;color:var(--mut)">No customer matched <b>"${esc(q)}"</b>.<br>Check the number, or register the customer first.</div>
        </div>`;
        return;
      }

      activeLookups[previewId] = found;
      const accNum = accNos(found).join(', ') || 'No account yet';
      const totalAcc = found.totalBalance;
      const kycColor = found.status === 'verified' ? '#00C864' : found.status === 'kyc_waiting' ? '#F59E0B' : '#94A3B8';
      const kycBg = found.status === 'verified' ? 'rgba(0,200,100,0.16)' : found.status === 'kyc_waiting' ? 'rgba(245,158,11,0.16)' : 'rgba(255,255,255,0.12)';
      const initials = esc(found.name).split(' ').map(w => w[0]).join('').slice(0, 2).toUpperCase();
      const accRows = (found.accounts || []).map(a => {
        const pct = found.totalBalance > 0 && a.balance > 0 ? Math.min(100, Math.round((a.balance / found.totalBalance) * 100)) : 0;
        return `<div style="padding:10px 12px;background:#F8FAFA;border-radius:10px;border:1px solid rgba(21,79,75,0.08);margin-bottom:6px">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;margin-bottom:6px">
            <div style="min-width:0">
              <div style="font-size:12px;font-weight:700;color:var(--ink)">${esc(a.type)}</div>
              <div style="font-size:10.5px;color:var(--mut);margin-top:1px">${esc(a.no)} &bull; ${esc(a.status)}</div>
            </div>
            <div style="text-align:right;flex-shrink:0">
              <div style="font-weight:700;font-size:13px;color:var(--pri);font-family:'Space Grotesk'">${esc(etbOrText(a.balance))}</div>
            </div>
          </div>
          <div style="display:flex;align-items:center;gap:8px">
            <div style="height:4px;flex:1;background:rgba(21,79,75,0.1);border-radius:4px;overflow:hidden"><div style="height:100%;width:${pct}%;background:linear-gradient(90deg,var(--pri),var(--acc));border-radius:4px"></div></div>
            <span style="font-size:10px;font-weight:600;color:var(--mut);min-width:26px;text-align:right">${pct}%</span>
          </div>
        </div>`;
      }).join('');

      const checkSvg = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>`;
      const warnSvg = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>`;

      box.innerHTML = `
        <div style="border-radius:16px;overflow:hidden;border:1px solid rgba(21,79,75,0.12);background:#fff;box-shadow:0 10px 30px -6px rgba(12,52,51,0.1)">

          <!-- Header -->
          <div style="background:linear-gradient(90deg,rgba(10,43,41,0.88) 0%,rgba(10,43,41,0.55) 50%,rgba(10,43,41,0.78) 100%),url('assets/hero-bg.jpg') center/cover no-repeat;padding:26px 28px;position:relative;overflow:hidden">
            <div style="display:flex;align-items:center;gap:22px;position:relative">
              <div style="position:relative;flex-shrink:0">
                <img src="${found.photo || ''}" alt="${esc(found.name)}"
                  style="width:88px;height:88px;border-radius:16px;object-fit:cover;border:2.5px solid rgba(255,255,255,0.35);box-shadow:0 8px 24px rgba(0,0,0,0.3)"
                  onerror="this.style.display='none';this.nextElementSibling.style.display='flex'">
                <div style="display:none;width:88px;height:88px;border-radius:16px;background:rgba(255,255,255,0.12);border:2.5px solid rgba(255,255,255,0.35);align-items:center;justify-content:center;font-size:28px;font-weight:800;color:#fff;font-family:'Space Grotesk'">${initials}</div>
              </div>
              <div style="flex:1;min-width:0">
                <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:6px">
                  <h4 style="margin:0;font-size:18px;font-weight:800;color:#fff;letter-spacing:-0.3px;line-height:1.2;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(found.name)}</h4>
                  <span style="background:${kycBg};color:${kycColor};font-size:10.5px;font-weight:700;padding:3px 10px;border-radius:20px;white-space:nowrap;flex-shrink:0;border:1px solid rgba(255,255,255,0.1)">${esc(found.kyc)}</span>
                </div>
                <div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-bottom:4px">
                  <span style="background:rgba(0,200,100,0.18);color:#53FE7A;font-size:10.5px;font-weight:600;padding:2px 8px;border-radius:6px;font-family:'Space Grotesk'">${esc(found.memberNumber || found.id)}</span>
                  <span style="background:rgba(255,255,255,0.1);color:rgba(255,255,255,0.9);font-size:10.5px;font-weight:500;padding:2px 8px;border-radius:6px;font-family:'Space Grotesk'">${esc(accNum)}</span>
                  <span style="background:rgba(255,255,255,0.08);color:rgba(255,255,255,0.8);font-size:10.5px;font-weight:500;padding:2px 8px;border-radius:6px">${esc(found.idType || 'Manual')}</span>
                </div>
                <div style="font-size:11px;color:rgba(255,255,255,0.65)">${esc([found.gender, found.age ? 'Age ' + found.age : '', 'Joined ' + (found.joinDate || '')].filter(Boolean).join(' • '))}</div>
              </div>
            </div>
          </div>

          <!-- KPI Strip -->
          <div style="display:grid;grid-template-columns:1fr 1fr 1fr;background:#F6F9F8;border-bottom:1px solid rgba(21,79,75,0.08)">
            <div style="padding:16px 22px;border-right:1px solid rgba(21,79,75,0.08)">
              <div style="font-size:10px;color:var(--mut);font-weight:600;text-transform:uppercase;letter-spacing:0.6px;margin-bottom:4px">Total Balance</div>
              <div style="font-size:15px;font-weight:700;color:var(--pri);font-family:'Space Grotesk'">${esc(etbOrText(totalAcc))}</div>
            </div>
            <div style="padding:16px 22px;border-right:1px solid rgba(21,79,75,0.08)">
              <div style="font-size:10px;color:var(--mut);font-weight:600;text-transform:uppercase;letter-spacing:0.6px;margin-bottom:4px">Shares</div>
              <div style="font-size:15px;font-weight:700;color:var(--ink);font-family:'Space Grotesk'">${found.shares || 0}</div>
            </div>
            <div style="padding:16px 22px">
              <div style="font-size:10px;color:var(--mut);font-weight:600;text-transform:uppercase;letter-spacing:0.6px;margin-bottom:4px">Active Loan</div>
              <div style="font-size:15px;font-weight:700;color:${found.activeLoan ? '#B45309' : 'var(--mut)'};font-family:'Space Grotesk'">${found.activeLoan ? 'ETB ' + (found.loanBalance || 0).toLocaleString() : 'None'}</div>
            </div>
          </div>

          <div style="padding:24px 28px">

            <!-- Member Details -->
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:16px 22px;margin-bottom:22px;padding-bottom:22px;border-bottom:1px solid rgba(21,79,75,0.08)">
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Date of Birth</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.dob || 'Not recorded')}</div>
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Phone</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink);font-family:'Space Grotesk'">${esc(found.phone)}</div>
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Occupation</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.occupation || 'Not recorded')}</div>
                ${found.employer ? `<div style="color:var(--mut);font-size:10.5px">${esc(found.employer)}</div>` : ''}
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Region</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.region || 'Not recorded')}</div>
                ${found.woreda ? `<div style="color:var(--mut);font-size:10.5px">${esc(found.woreda)}</div>` : ''}
              </div>
              <div style="grid-column:1/-1">
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Full Address</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.address || 'Not recorded')}</div>
              </div>
              <div style="grid-column:1/-1">
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Nominee / Emergency Contact</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.nominee || 'Not Provided')}</div>
              </div>
            </div>

            <!-- Account Portfolio -->
            <div style="margin-bottom:22px">
              <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase;letter-spacing:0.8px;margin-bottom:12px">Account Portfolio</div>
              ${accRows || '<div style="font-size:12px;color:var(--mut)">No accounts yet</div>'}
            </div>

            <!-- Registration & Verification Footer -->
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;padding-top:18px;border-top:1px solid rgba(21,79,75,0.08)">
              <div style="padding:8px 10px;background:#F6F9F8;border-radius:8px">
                <div style="color:var(--mut);font-size:10px;font-weight:600;margin-bottom:2px">Registration Method</div>
                <div style="font-size:12px;font-weight:700;color:var(--ink)">${esc(found.idType || 'Not recorded')}</div>
              </div>
              <div style="padding:8px 10px;background:#F6F9F8;border-radius:8px">
                <div style="color:var(--mut);font-size:10px;font-weight:600;margin-bottom:2px">Branch</div>
                <div style="font-size:12px;font-weight:700;color:var(--ink)">${esc(found.branch || 'Not recorded')}</div>
              </div>
              <div style="grid-column:1/-1;padding:10px 12px;border-radius:10px;background:${found.hasSig ? '#EBF4F3' : '#FFF7ED'};color:${found.hasSig ? '#154F4B' : '#B45309'};border:1px solid ${found.hasSig ? 'rgba(21,79,75,0.14)' : '#FED7AA'}">
                <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
                  <div style="display:flex;align-items:center;gap:6px">
                    <span style="display:inline-flex;flex-shrink:0">${found.hasSig ? checkSvg : warnSvg}</span>
                    <div style="font-weight:700;font-size:12px;line-height:1.2">${found.hasSig ? 'Signature on File' : 'Missing Signature'}</div>
                  </div>
                  ${found.hasSig ? `<span style="font-size:10.5px;font-weight:600;color:var(--mut)">${esc(found.name)}</span>` : ''}
                </div>
                ${found.hasSig ? (found.signature
          ? `<div style="margin-top:8px;padding:8px 12px;background:#fff;border-radius:8px;border:1px solid rgba(21,79,75,0.12);display:flex;align-items:center;justify-content:center"><img src="${found.signature}" alt="Signature" style="display:block;max-height:48px;object-fit:contain;mix-blend-mode:multiply"></div>`
          : '') : ''}
              </div>
              <div style="grid-column:1/-1;display:flex;align-items:center;gap:7px;padding:9px 12px;border-radius:8px;background:${found.hasPhoto ? '#EBF4F3' : '#FFF7ED'};color:${found.hasPhoto ? '#154F4B' : '#B45309'}">
                <span style="display:inline-flex;flex-shrink:0">${found.hasPhoto ? checkSvg : warnSvg}</span>
                <div style="font-weight:700;font-size:11.5px;line-height:1.2">${found.hasPhoto ? 'Photo on File' : 'Photo Missing'}</div>
              </div>
            </div>

          </div>
        </div>
      `;
    }

    function renderPayCatGrids() {
      const trGrid = $('#payTrxnCatGrid');
      if (trGrid) {
        trGrid.innerHTML = PAY_CATEGORIES.map(([title, desc, filterType]) => `
          <button type="button" class="pay-cat-card" onclick="filterTrxnLedger('${esc(filterType)}','${esc(title)}')">
            <div class="pay-cat-icon">⇄</div>
            <div style="flex:1"><div style="font-size:13px;font-weight:800;color:var(--ink)">${esc(title)}</div><div style="font-size:11px;color:var(--mut)">${esc(desc)}</div></div>
            <span style="color:var(--mut);font-weight:800">›</span>
          </button>
        `).join('');
      }
      const authGrid = $('#payAuthCatGrid');
      if (authGrid) {
        authGrid.className = 'pro-tile-grid';
        const authIcons = [
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 5v14M5 12l7 7 7-7"/></svg>`,
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/></svg>`,
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 19V5M5 12l7-7 7 7"/></svg>`,
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><rect x="2" y="5" width="20" height="14" rx="2"/><line x1="2" y1="10" x2="22" y2="10"/></svg>`,
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><circle cx="12" cy="12" r="9"/><path d="M9 12l2 2 4-4"/></svg>`,
          `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><polyline points="17 1 21 5 17 9"/><path d="M3 11V9a4 4 0 0 1 4-4h14"/><polyline points="7 23 3 19 7 15"/><path d="M21 13v2a4 4 0 0 1-4 4H3"/></svg>`
        ];
        const tones = ['', 'teal', 'rose', 'amber', 'sky', ''];
        authGrid.innerHTML = PAY_CATEGORIES.slice(1, 4).map(([title, desc], idx) => `
          <div class="pro-tile" style="cursor:default">
            <div class="pro-tile-ico ${tones[idx % tones.length]}">${authIcons[idx % authIcons.length]}</div>
            <div class="pro-tile-body">
              <div class="pro-tile-title">${esc(title)}</div>
              <div class="pro-tile-sub">${esc(desc)}</div>
            </div>
          </div>
        `).join('');
      }
    }

    let trxnFilterType = '';
    function filterTrxnLedger(type, title) {
      trxnFilterType = type;
      if ($('#payTrxnLedgerTitle')) $('#payTrxnLedgerTitle').textContent = title;
      renderPayTables();
    }

    function renderPayTables() {
      renderPayCatGrids();
      const authList = PAY_TRXNS.filter(t => t.status === 'Needs Auth');
      const pendList = PAY_TRXNS.filter(t => t.status === 'Pending' || t.status === 'Needs Auth');
      if ($('#payAuthCount')) { $('#payAuthCount').textContent = authList.length; $('#payAuthCount').hidden = !authList.length; }
      if ($('#payPendCount')) { $('#payPendCount').textContent = pendList.length; $('#payPendCount').hidden = !pendList.length; }
      
      const trTbody = $('#payTrxnsTbody');
      if (trTbody) {
        const list = trxnFilterType ? PAY_TRXNS.filter(t => t.type === trxnFilterType) : PAY_TRXNS;
        trTbody.innerHTML = list.map(t => {
          const pill = t.status === 'Completed' ? 'ok' : 'review';
          return `<tr><td><span class="cbs-code-chip">${esc(t.ref)}</span></td><td><b>${esc(t.type)}</b></td><td>${esc(t.member)}</td><td>${esc(t.ch)}</td><td><b>ETB ${t.amt.toLocaleString()}</b></td><td><span class="dash-status-pill ${pill}">${esc(t.status)}</span></td></tr>`;
        }).join('') || `<tr><td colspan="6" style="text-align:center;padding:20px;color:var(--mut)">No transactions recorded.</td></tr>`;
      }

      const authTbody = $('#payAuthTbody');
      if (authTbody) {
        authTbody.innerHTML = authList.length ? authList.map(t => `
          <tr>
            <td><span class="cbs-code-chip">${esc(t.ref)}</span></td>
            <td><b>${esc(t.type)}</b></td>
            <td>${esc(t.member)}</td>
            <td><b>ETB ${t.amt.toLocaleString()}</b></td>
            <td style="text-align:right;display:flex;gap:6px;justify-content:flex-end">
              <button type="button" class="btn-table-action" title="View Detail" onclick="viewPayDetail('${esc(t.ref)}', true)">${EYE_ICO}View</button>
              <button type="button" class="btn-table-action" onclick="authorizePayTrxn('${esc(t.ref)}', true)">Authorize</button>
              <button type="button" class="btn-table-action" style="color:#DC2626" onclick="authorizePayTrxn('${esc(t.ref)}', false)">Reject</button>
            </td>
          </tr>`).join('') : `<tr><td colspan="5" style="text-align:center;padding:20px;color:var(--mut)">All transactions authorized.</td></tr>`;
      }

      const pendTbody = $('#payPendingTbody');
      if (pendTbody) {
        pendTbody.innerHTML = pendList.length ? pendList.map(t => `
          <tr>
            <td><span class="cbs-code-chip">${esc(t.ref)}</span></td>
            <td><b>${esc(t.type)}</b></td>
            <td>${esc(t.member)}</td>
            <td>${esc(t.ch)}</td>
            <td><b>ETB ${t.amt.toLocaleString()}</b></td>
            <td style="text-align:right;display:flex;gap:6px;justify-content:flex-end">
              <button type="button" class="btn-table-action" title="View Detail" onclick="viewPayDetail('${esc(t.ref)}', false)">${EYE_ICO}View</button>
            </td>
          </tr>`).join('') : `<tr><td colspan="6" style="text-align:center;padding:20px;color:var(--mut)">No pending transactions.</td></tr>`;
      }

    }

    function showModuleNotice(moduleName) {
      let toast = $('#cbsToast');
      if (!toast) {
        toast = document.createElement('div');
        toast.id = 'cbsToast';
        toast.className = 'cbs-toast';
        document.body.appendChild(toast);
      }
      toast.innerHTML = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#53FE7A" stroke-width="2.5"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg> <span><b>${esc(moduleName)} Module</b> is scheduled for release. Currently <b>Registration</b> is active.</span>`;
      toast.classList.add('show');
      clearTimeout(window.__toastTimer);
      window.__toastTimer = setTimeout(() => {
        toast.classList.remove('show');
      }, 3500);
    }


    function signOut() {
      resetAllData();
      view('login');
    }

    // Filled in from the signed-in person's profile (auth-rbac.js).
    let staffOfficer = { id: '', name: '', branch: '' };

    function lerr(id, m) {
      const f = $('#' + id).closest('.f');
      f.classList.toggle('bad', !m);
      f.querySelector('.err').textContent = m || '';
      return !m;
    }

    // Signing in is handled by auth-rbac.js. This only runs when the server library could not load.
    $('#lgo').onclick = () => showModuleNotice('The server cannot be reached. Check the internet connection and reload the page.');

    $('#goForm').onclick = () => {
      const f = $('[data-chips=channel]'), c = chan();
      f.classList.toggle('bad', !c);
      f.querySelector('.err').textContent = c ? '' : 'Select a channel · ዘዴ ይምረጡ';
      if (!c) return;
      view('main');
      go(0);
      save();
    };
    $('#chg').onclick = () => view('pick');

    /* Logout button in sidebar */
    $('#logoutBtn').onclick = () => {
      resetAllData();
      view('login');
    };

    /* Keyboard shortcuts (Ctrl+K search/step jump) */
    window.addEventListener('keydown', e => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        if (views.indexOf('main') !== -1 && !$('#main').hidden) {
          go((cur + 1) % 5);
        }
      }
    });


    /* Mobile sidebar toggle */
    $('#mobileNavBtn').onclick = () => {
      const sb = $('#appSidebar');
      if (sb.style.display === 'flex') {
        sb.style.display = 'none';
      } else {
        sb.style.display = 'flex';
        sb.style.position = 'fixed';
        sb.style.zIndex = '999';
        sb.style.width = '270px';
      }
    };

    /* ===== FAYDA EKYC AUTO-FILL ===== */
    const FAYDA_API = '';
    const FY = { txn: null, id: null, busy: false };
    const fyLocked = ['fn', 'fa', 'gf', 'sex', 'dob'];

    function fyMsg(t, cls) {
      const b = $('#fyBox');
      b.hidden = false;
      b.className = 'fy noprint' + (cls ? ' ' + cls : '');
      $('#fyMsg').innerHTML = t;
    }

    async function fyCall(path, body) {
      if (!FAYDA_API) return { ok: false, error: 'the Fayda service is not available. Enter the details from the ID card by hand.' };
      const r = await fetch(FAYDA_API + path, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
      });
      if (!r.ok) throw new Error('Server error ' + r.status);
      return r.json();
    }

    const fyIds = () => {
      const fan = $('#fan').value.replace(/\D/g, ''), fin = $('#fin').value.replace(/\D/g, '');
      return fan.length === 16 ? { fan } : fin.length === 12 ? { fin } : null;
    };

    function fyUnlock() {
      window.__fyOk = false;
      FY.txn = FY.id = null;
      fyLocked.forEach(id => $('#' + id).closest('.f').classList.remove('lk'));
      $('#fyResetRow').hidden = true;
    }

    async function fyStart() {
      const id = fyIds();
      if (!id || FY.busy) return;
      const key = JSON.stringify(id);
      if (key === FY.id && FY.txn) return;
      FY.busy = true;
      FY.id = key;
      fyMsg('<span class="spin"></span>Sending OTP to your Fayda phone…');
      $('#fyOtpRow').hidden = true;
      try {
        const r = await fyCall('/otp', id);
        if (!r.ok) throw new Error(r.error || 'Could not send OTP');
        FY.txn = r.txnId;
        fyMsg('<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-right:6px"><polyline points="20 6 9 17 4 12"/></svg>OTP sent to the phone registered with this Fayda ID. Enter it below.' + (FAYDA_API ? '' : '<br><small>DEMO mode — use 123456</small>'));
        $('#fyOtpRow').hidden = false;
        $('#fyOtp').value = '';
        $('#fyOtp').focus();
      } catch (e) {
        FY.id = null;
        fyMsg('Could not reach Fayda: ' + esc(e.message), 'bad2');
        $('#fyOtpRow').hidden = false;
        $('#fyOtp').hidden = true;
      }
      FY.busy = false;
    }

    const fyPick = (v, l) => Array.isArray(v)
      ? (((v.find(x => x.language === l) || v[0]) || {}).value || '')
      : (v && typeof v === 'object' ? (v[l] || v.eng || v.amh || '') : v || '');

    function fyDate(v) {
      if (!v) return '';
      const m = String(v).match(/(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/);
      return m ? `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}` : '';
    }

    function fySet(id, v) {
      const e = $('#' + id);
      if (e && v) {
        e.value = v;
        e.dispatchEvent(new Event('input', { bubbles: true }));
      }
    }

    function fySetPhoto(b64) {
      try {
        let src = b64.startsWith('data:') ? b64 : 'data:image/jpeg;base64,' + b64;
        const bin = atob(src.split(',')[1]), u = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
        const f = new File([u], 'fayda-photo.jpg', { type: 'image/jpeg' }), dt = new DataTransfer();
        dt.items.add(f);
        $('#ph').innerHTML = `<img alt="Applicant photo" src="${src}"><input type="file" name="photo" id="photo" accept="image/*">`;
        $('#photo').files = dt.files;
        $('#photo').onchange = onPhoto;
      } catch (e) { }
    }

    function fyApply(d) {
      const full = (fyPick(d.name, 'amh') || fyPick(d.name, 'eng') || d.name_en || '').toString().trim(),
        p = full.split(/\s+/);
      if (!full && (d.given_name || d.family_name)) {
        fySet('fn', fyPick(d.given_name, 'amh') || fyPick(d.given_name, 'eng'));
        fySet('fa', fyPick(d.family_name, 'amh') || fyPick(d.family_name, 'eng'));
      } else {
        fySet('fn', p[0]);
        fySet('fa', p[1]);
        fySet('gf', p.slice(2).join(' '));
      }
      const g = String(fyPick(d.gender, 'eng') || d.sex || '').toLowerCase();
      if (g) {
        const o = [...$('#sex').options].find(o => /^(m|male|ወንድ)/.test(g) ? /Male/.test(o.text) && !/Female/.test(o.text) : /Female/.test(o.text));
        if (o) $('#sex').value = o.value;
      }
      fySet('dob', fyDate(d.birthdate || d.dob));
      fySet('phone', (d.phone_number || d.phone || '').replace(/^\+251/, '0'));
      fySet('email', d.email);
      const a = d.address || {};
      if (typeof a === 'object') {
        fySet('region', fyPick(a.region, 'eng') || fyPick(a.region, 'amh'));
        fySet('subcity', fyPick(a.zone || a.subcity, 'eng') || fyPick(a.zone || a.subcity, 'amh'));
        fySet('woreda', fyPick(a.woreda, 'eng'));
      }
      if (d.picture || d.photo) fySetPhoto(d.picture || d.photo);
      fyLocked.forEach(id => {
        const f = $('#' + id).closest('.f');
        if ($('#' + id).value) f.classList.add('lk');
      });
      $$('#g1 .f,#g2 .f').forEach(f => f.classList.remove('bad'));
      save();
    }

    async function fyVerify() {
      const otp = $('#fyOtp').value.replace(/\D/g, '');
      if (otp.length < 4 || FY.busy || !FY.txn) return;
      FY.busy = true;
      fyMsg('<span class="spin"></span>Verifying and fetching your details…');
      try {
        const r = await fyCall('/kyc', { ...fyIds(), txnId: FY.txn, otp });
        if (!r.ok) throw new Error(r.error || 'Verification failed');
        fyApply(r.data || {});
        window.__fyOk = true;
        fyMsg('<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-right:6px"><polyline points="20 6 9 17 4 12"/></svg><b>Verified with Fayda · በፋይዳ ተረጋግጧል</b> — your details were filled in automatically.' + (FAYDA_API ? '' : '<br><small>DEMO data — not a real person</small>'), 'ok');
        $('#fyOtpRow').hidden = true;
        $('#fyResetRow').hidden = false;
      } catch (e) {
        fyMsg('<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;margin-right:6px"><circle cx="12" cy="12" r="10"/><line x1="15" y1="9" x2="9" y2="15"/><line x1="9" y1="9" x2="15" y2="15"/></svg>' + esc(e.message), 'bad2');
        $('#fyOtpRow').hidden = false;
      }
      FY.busy = false;
    }

    ['fan', 'fin'].forEach(id => $('#' + id).addEventListener('input', () => {
      if (FY.id && JSON.stringify(fyIds() || {}) !== FY.id) {
        const was = window.__fyOk;
        fyUnlock();
        $('#fyBox').hidden = true;
        if (was) ['fn', 'fa', 'gf', 'dob', 'phone'].forEach(i => $('#' + i).value = '');
      }
      clearTimeout(FY.t);
      FY.t = setTimeout(fyStart, 350);
    }));

    $('#fyOtp').addEventListener('input', e => {
      e.target.value = e.target.value.replace(/\D/g, '').slice(0, 6);
      if (e.target.value.length === 6) fyVerify();
    });
    $('#fyVerify').onclick = fyVerify;
    $('#fyResend').onclick = () => {
      FY.txn = null;
      FY.id = null;
      fyStart();
    };
    $('#fyReset').onclick = () => {
      fyUnlock();
      $('#fyBox').hidden = true;
      ['fn', 'fa', 'gf', 'sex', 'dob', 'phone', 'email'].forEach(i => $('#' + i).value = '');
      save();
    };

    $$('input[name=channel]').forEach(r => r.addEventListener('change', () => {
      if (chan() !== 'Fayda') {
        fyUnlock();
        $('#fyBox').hidden = true;
      }
    }));

    /* ===== INITIALIZATION ===== */
    resetAllData();
    go(0);
    view('login');
    window.addEventListener('pageshow', e => {
      if (e.persisted) resetAllData();
    });
    const LOAN_FILES = [];


    const LOAN_PANES = {
      overview: 'loanPaneOverview', create: 'loanPaneCreate', files: 'loanPaneFiles',
      collateral: 'loanPaneCollateral', colCat: 'loanPaneColCat', loanCat: 'loanPaneLoanCat',
      groups: 'loanPaneGroups', products: 'loanPaneProducts', config: 'loanPaneConfig',
      committee: 'loanPaneCommittee', batch: 'loanPaneBatch', requests: 'loanPaneRequests',
      performance: 'loanPanePerformance'
    };

    function openLoanTab(tab, btn) {
      Object.values(LOAN_PANES).forEach(id => { const el = $('#' + id); if (el) el.hidden = true; });
      const target = $('#' + (LOAN_PANES[tab] || 'loanPaneOverview'));
      if (target) target.hidden = false;
      $$('#loanSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.loanTab === tab));
      if (!btn) {
        const b = $(`#loanSubBar .pay-sub-btn[data-loan-tab="${tab}"]`);
        if (b) b.classList.add('active');
      }
      renderLoanTables();
    }

    

    

    function renderLoanTables() {
      const pendingComm = LOAN_FILES.filter(x => x.status === 'Pending');
      if ($('#loanCommCount')) { $('#loanCommCount').textContent = pendingComm.length; $('#loanCommCount').hidden = !pendingComm.length; }

      const q = ($('#loanFileSearch')?.value || '').trim().toLowerCase();
      const files = q ? LOAN_FILES.filter(f => f.id.toLowerCase().includes(q) || f.customer.toLowerCase().includes(q)) : LOAN_FILES;
      if ($('#loanFilesTbody')) {
        $('#loanFilesTbody').innerHTML = files.map(f => `<tr>
          <td><span class="cbs-code-chip">${esc(f.id)}</span></td><td><b>${esc(f.customer)}</b></td><td>${esc(f.product)}</td>
          <td><b>ETB ${f.reqAmt.toLocaleString()}</b></td><td>ETB ${f.disbursed.toLocaleString()}</td><td>${esc(f.stage)}</td>
          <td><span class="dash-status-pill ${f.status==='Active'?'ok':'review'}">${esc(f.status)}</span></td>
        </tr>`).join('') || `<tr><td colspan="8" style="text-align:center;padding:20px;color:var(--mut)">No loan files.</td></tr>`;
      }
      if ($('#loanCommTbody')) {
        $('#loanCommTbody').innerHTML = pendingComm.length ? pendingComm.map(f => `<tr>
          <td><span class="cbs-code-chip">${esc(f.id)}</span></td><td><b>${esc(f.customer)}</b></td><td>${esc(f.product)}</td><td><b>ETB ${f.reqAmt.toLocaleString()}</b></td>
          <td><span class="dash-status-pill review">${esc(f.status)}</span></td>
          <td style="text-align:right;display:flex;gap:6px;justify-content:flex-end">
            <button type="button" class="btn-table-action" title="View Detail" onclick="viewLoanCommDetail('${esc(f.id)}')">${EYE_ICO}View</button>
            <button type="button" class="btn-table-action" onclick="decideLoanApp('${esc(f.id)}', true)">Approve</button>
            <button type="button" class="btn-table-action" style="color:#DC2626" onclick="decideLoanApp('${esc(f.id)}', false)">Reject</button>
          </td>
        </tr>`).join('') : `<tr><td colspan="6" style="text-align:center;padding:20px;color:var(--mut)">No pending committee applications.</td></tr>`;
      }
    }

    const EYE_ICO = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:-2px;margin-right:3px"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>`;

    function findMemberForDetail(str) {
      const s = (str || '').toLowerCase();
      const list = (typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS : []);
      return list.find(m => (m.id && s.includes(m.id.toLowerCase())) || (m.memberNumber && s.includes(m.memberNumber.toLowerCase())) || (m.name && s === m.name.toLowerCase())) || null;
    }

    function openDetailModal(badge, title, fields, actionsHtml, memberStr) {
      const m = $('#cbsDetailModal');
      if (!m) return;
      $('#detModalBadge').textContent = badge || 'RECORD DETAIL';
      $('#detModalTitle').textContent = title || 'Details';
      const cust = memberStr ? findMemberForDetail(memberStr) : null;
      let custHtml = '';
      if (cust) {
        const initials = esc(cust.name || 'M').split(' ').map(w => w[0]).join('').slice(0, 2).toUpperCase();
        const sigBlock = cust.hasSig ? (cust.signature
          ? `<img src="${cust.signature}" alt="Signature" style="max-height:36px;object-fit:contain;mix-blend-mode:multiply">`
          : '<span style="font-size:11px;font-weight:700">On file</span>')
          : `<span style="font-size:11px;color:#B45309;font-weight:700">Missing Signature</span>`;
        const accList = (cust.accounts || []).map(a => `<span class="cbs-code-chip" style="font-size:10.5px">${esc(a.type)}: ${esc(etbOrText(a.balance))}</span>`).join(' ');
        custHtml = `
          <div style="padding:14px;border-radius:14px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.12)">
            <div style="display:flex;align-items:center;gap:14px;margin-bottom:12px">
              <img src="${cust.photo || ''}" alt="${esc(cust.name)}" style="width:68px;height:68px;border-radius:14px;object-fit:cover;border:2.5px solid #00C864;flex-shrink:0" onerror="this.style.display='none';this.nextElementSibling.style.display='flex'">
              <div style="display:none;width:68px;height:68px;border-radius:14px;background:#154F4B;color:#fff;font-weight:800;font-size:22px;align-items:center;justify-content:center;flex-shrink:0">${initials}</div>
              <div style="flex:1;min-width:0">
                <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
                  <div style="font-size:15.5px;font-weight:800;color:var(--ink)">${esc(cust.name)}</div>
                  <span class="dash-status-pill ${cust.status === 'verified' ? 'ok' : 'review'}">${esc(cust.kyc || 'Pending')}</span>
                </div>
                <div style="font-size:11.5px;color:var(--mut);margin-top:2px">${esc(cust.memberNumber || cust.id)} &bull; ${esc(cust.phone || '')} &bull; ${esc(cust.idType || '')}</div>
                <div style="font-size:11px;color:var(--mut);margin-top:2px">${esc(cust.occupation || '')} &bull; ${esc(cust.address || '')}</div>
              </div>
            </div>
            <div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:8px;margin-bottom:10px">
              <div style="padding:8px 10px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.08)"><div style="font-size:9.5px;color:var(--mut);font-weight:700;text-transform:uppercase">Total Balance</div><div style="font-size:13px;font-weight:800;color:var(--pri);font-family:'Space Grotesk'">${esc(etbOrText(cust.totalBalance))}</div></div>
              <div style="padding:8px 10px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.08)"><div style="font-size:9.5px;color:var(--mut);font-weight:700;text-transform:uppercase">Shares</div><div style="font-size:13px;font-weight:800;color:var(--ink);font-family:'Space Grotesk'">${cust.shares || 0}</div></div>
              <div style="padding:8px 10px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.08)"><div style="font-size:9.5px;color:var(--mut);font-weight:700;text-transform:uppercase">Active Loan</div><div style="font-size:13px;font-weight:800;color:${cust.activeLoan?'#B45309':'var(--mut)'};font-family:'Space Grotesk'">${cust.activeLoan ? 'ETB ' + (cust.loanBalance || 0).toLocaleString() : 'None'}</div></div>
            </div>
            ${accList ? `<div style="display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px">${accList}</div>` : ''}
            <div style="display:flex;align-items:center;justify-content:space-between;padding:8px 12px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.1)">
              <span style="font-size:10.5px;font-weight:700;color:var(--pri);text-transform:uppercase">Signature on File</span>
              ${sigBlock}
            </div>
          </div>`;
      }
      const gridHtml = `<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px">${fields.map(([k, v]) => `
        <div style="padding:9px 11px;background:#F8FAFA;border-radius:10px;border:1px solid rgba(21,79,75,0.08)">
          <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase;margin-bottom:2px">${esc(k)}</div>
          <div style="font-size:12.5px;font-weight:700;color:var(--ink)">${esc(String(v))}</div>
        </div>`).join('')}</div>`;
      $('#detModalBody').innerHTML = custHtml + gridHtml;
      $('#detModalActions').innerHTML = (actionsHtml || '') + `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" onclick="$('#cbsDetailModal').hidden=true">Close</button>`;
      m.hidden = false;
    }

    function viewPayDetail(ref, isAuth) {
      const t = PAY_TRXNS.find(x => x.ref === ref);
      if (!t) return;
      const acts = isAuth
        ? `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="authorizePayTrxn('${esc(t.ref)}',true);$('#cbsDetailModal').hidden=true">Authorize</button><button type="button" class="btn s" style="color:#DC2626;padding:8px 14px;font-size:12.5px" onclick="authorizePayTrxn('${esc(t.ref)}',false);$('#cbsDetailModal').hidden=true">Reject</button>`
        : '';
      openDetailModal('PAYMENT TRANSACTION', t.ref, [
        ['Transaction Type', t.type], ['Status', t.status],
        ['Member / Account', t.member], ['Channel', t.ch || 'Internal CBS'],
        ['Amount', 'ETB ' + (t.amt || 0).toLocaleString()], ['Branch', t.branch || 'Not recorded'], ['Entered by', t.maker || 'Not recorded'], ['Date', t.at ? new Date(t.at).toLocaleString('en-GB') : 'Not recorded']
      ], acts, t.member);
    }

    function viewLoanCommDetail(id) {
      const f = LOAN_FILES.find(x => x.id === id);
      if (!f) return;
      const acts = `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="decideLoanApp('${esc(f.id)}',true);$('#cbsDetailModal').hidden=true">Approve</button><button type="button" class="btn s" style="color:#DC2626;padding:8px 14px;font-size:12.5px" onclick="decideLoanApp('${esc(f.id)}',false);$('#cbsDetailModal').hidden=true">Reject</button>`;
      openDetailModal('CREDIT COMMITTEE', f.id, [
        ['Customer', f.customer], ['Product', f.product],
        ['Requested Amount', 'ETB ' + f.reqAmt.toLocaleString()], ['Disbursed', 'ETB ' + f.disbursed.toLocaleString()],
        ['Stage', f.stage], ['Status', f.status]
      ], acts, f.customer);
    }

  

function openLoanGroup(group, btn) {
  const colBar = document.getElementById('loanSubGroupCollateral');
  const portBar = document.getElementById('loanSubGroupPortfolio');
  if (colBar) colBar.hidden = group !== 'collateral';
  if (portBar) portBar.hidden = group !== 'portfolio';
  document.querySelectorAll('#loanSubBar .pay-sub-btn').forEach(b => b.classList.remove('active'));
  if (btn) btn.classList.add('active');
  if (group === 'collateral') {
    const first = colBar && colBar.querySelector('[data-loan-tab="collateral"]');
    if (typeof openLoanTab === 'function') openLoanTab('collateral', first, 'collateral');
  } else if (group === 'portfolio') {
    const first = portBar && portBar.querySelector('[data-loan-tab="loanCat"]');
    if (typeof openLoanTab === 'function') openLoanTab('loanCat', first, 'portfolio');
  }
}
(function wrapOpenLoanTab() {
  const orig = window.openLoanTab;
  if (typeof orig !== 'function') return;
  window.openLoanTab = function(tab, btn, group) {
    orig(tab, btn);
    const colBar = document.getElementById('loanSubGroupCollateral');
    const portBar = document.getElementById('loanSubGroupPortfolio');
    if (!group) {
      if (colBar) colBar.hidden = true;
      if (portBar) portBar.hidden = true;
    } else {
      if (colBar) colBar.hidden = group !== 'collateral';
      if (portBar) portBar.hidden = group !== 'portfolio';
      const topBtn = document.querySelector(`#loanSubBar [data-loan-group="${group}"]`);
      if (topBtn) {
        document.querySelectorAll('#loanSubBar .pay-sub-btn').forEach(b => b.classList.remove('active'));
        topBtn.classList.add('active');
      }
      const subBar = group === 'collateral' ? colBar : portBar;
      if (subBar) {
        subBar.querySelectorAll('.pay-sub-btn').forEach(b => b.classList.toggle('active', b.getAttribute('data-loan-tab') === tab));
      }
    }
  };
})();

(function initStaffAiDrag() {
  const fab = document.getElementById('staffAiFab');
  if (!fab) return;
  let dragging = false, moved = false, sx = 0, sy = 0, ol = 0, ot = 0;
  function start(cx, cy) {
    const r = fab.getBoundingClientRect();
    dragging = true; moved = false; sx = cx; sy = cy; ol = r.left; ot = r.top;
    fab.style.right = 'auto'; fab.style.bottom = 'auto';
    fab.style.left = ol + 'px'; fab.style.top = ot + 'px';
    fab.style.cursor = 'grabbing'; fab.style.transition = 'none';
  }
  function move(cx, cy) {
    if (!dragging) return;
    const dx = cx - sx, dy = cy - sy;
    if (Math.abs(dx) > 4 || Math.abs(dy) > 4) moved = true;
    if (!moved) return;
    fab.style.left = Math.min(Math.max(8, ol + dx), window.innerWidth - fab.offsetWidth - 8) + 'px';
    fab.style.top = Math.min(Math.max(8, ot + dy), window.innerHeight - fab.offsetHeight - 8) + 'px';
  }
  function end() {
    if (!dragging) return;
    dragging = false; fab.style.cursor = 'grab'; fab.style.transition = '';
    if (!moved) toggleStaffAi();
  }
  fab.addEventListener('mousedown', e => { e.preventDefault(); start(e.clientX, e.clientY); });
  window.addEventListener('mousemove', e => move(e.clientX, e.clientY));
  window.addEventListener('mouseup', end);
  fab.addEventListener('touchstart', e => { if (e.touches.length === 1) start(e.touches[0].clientX, e.touches[0].clientY); }, { passive: true });
  window.addEventListener('touchmove', e => { if (dragging && e.touches.length === 1) move(e.touches[0].clientX, e.touches[0].clientY); }, { passive: true });
  window.addEventListener('touchend', end);
})();
if (typeof renderCoa === 'function') renderCoa();

/* ============================================================================
   OPERATIONS & CONTROL: AUDITING, REPORTS, ADMIN, GLOBAL SEARCH
   ============================================================================ */

/* ============================================================================
   FINANCE MODULE (10 SACCO CORE BANKING SUB-MODULES)
   ============================================================================ */
const FIN_PANES = {
  overview: 'finPaneOverview', trial: 'finPaneTrial', dailyTrial: 'finPaneDailyTrial',
  journal: 'finPaneJournal', cashPos: 'finPaneCashPos', glReports: 'finPaneGlReports',
  dividends: 'finPaneDividends', assets: 'finPaneAssets', income: 'finPaneIncome',
  profitLoss: 'finPaneProfitLoss', closing: 'finPaneClosing'
};

function openFinTab(tab, btn) {
  Object.values(FIN_PANES).forEach(id => { const el = $('#' + id); if (el) el.hidden = true; });
  const target = $('#' + (FIN_PANES[tab] || 'finPaneOverview'));
  if (target) target.hidden = false;
  $$('#finSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.finTab === tab));
  if (!btn) {
    const b = $(`#finSubBar .pay-sub-btn[data-fin-tab="${tab}"]`);
    if (b) b.classList.add('active');
  }
  renderAllFinanceModules();
}

/* ============================================================================
   8-MODULE AUDITING SUITE (BRANCH & HO RECONCILIATION)
   ============================================================================ */

/* ============================================================================
   13-MODULE CORE BANKING REPORTS SUITE
   ============================================================================ */

/* ============================================================================
   BUY / ALLOCATE MEMBER SHARES (ACCOUNT NO. SEARCH — NO AUTO-ASSIGN)
   ============================================================================ */

