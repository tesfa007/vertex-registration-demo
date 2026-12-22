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
      const sharePrice = num('price') || 1000;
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
        await submitApplication(d);
        $('#topbarStepTitle').textContent = 'Confirmation · ማረጋገጫ';
        $('#stepCounterBadge').textContent = 'Complete';
        $('#stepCounterLabel').textContent = 'ተጠናቋል';
        $('#pg').style.width = '100%';
        const refCode = Date.now().toString().slice(-6);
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
            Thank you, <b>${esc([d.fn, d.fa, d.gf].filter(Boolean).join(' '))}</b>. Your member registration has been successfully received by Vertex SACCO CBS.
          </p>
        </div>

        <div class="receipt-card">
          <div class="receipt-header">
            <div>
              <div class="receipt-eyebrow">Official Receipt · ይፋዊ ደረሰኝ</div>
              <div class="receipt-ref">
                <span class="receipt-ref-label">Ref:</span>
                <span class="receipt-ref-val">VSC-${refCode}</span>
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
              <span class="receipt-k">Initial Settlement · የመክፈያ ድምር</span>
              <span class="receipt-v" style="font-family:'Space Grotesk',monospace;font-size:14px;color:var(--pri)">ETB ${totalReceipt.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Channel · ዘዴ</span>
              <span class="receipt-v">${d.channel === 'Fayda' ? 'Fayda National ID (Fast eKYC)' : 'Manual Document Verification'}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Branch &amp; Desk Officer · ቅርንጫፍ</span>
              <span class="receipt-v">${esc(staffOfficer.branch)} · ${esc(staffOfficer.name)}</span>
            </div>
            <div class="receipt-item">
              <span class="receipt-k">Status · ሁኔታ</span>
              <span class="receipt-status">
                <span class="status-indicator"></span>
                <span>Received · በሂደት ላይ</span>
              </span>
            </div>
          </div>

          <div class="receipt-notice">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="notice-icon"><circle cx="12" cy="12" r="10"></circle><line x1="12" y1="16" x2="12" y2="12"></line><line x1="12" y1="8" x2="12.01" y2="8"></line></svg>
            <span>Confirmation SMS sent to <b>${esc(d.phone)}</b>. Please bring 2 passport photos to branch for passbook collection.</span>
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
    async function submitApplication(d) {
      return true;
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
        renderDashChart('6m');
        animateDashKpis();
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
    const REG_CUSTOMERS = [
      {
        id: 'VTX0018021', name: 'Abebe Bikila Desta', phone: '0911223344', fan: 'FAN-9284-1102',
        hasPhoto: true, hasSig: true, status: 'verified', kyc: 'Verified',
        photo: 'https://randomuser.me/api/portraits/men/32.jpg',
        gender: 'Male', dob: 'March 14, 1988', age: 36,
        region: 'Addis Ababa', woreda: 'Bole Sub-City, Woreda 05', kebele: 'Kebele 06',
        address: 'Bole Sub-City, Woreda 05, Kebele 06, Addis Ababa',
        idType: 'Fayda NID', memberNumber: 'VTX0018021',
        joinDate: 'Oct 12, 2026', payMethod: 'Telebirr SuperApp',
        branch: 'Bole Main', desk: '#02',
        nominee: 'Chaltu Bikila (Sister) \u00b7 0944556600',
        occupation: 'Civil Engineer', employer: 'Ethiopian Roads Authority',
        bal: 18450,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 18450, monthlyPledge: 1500, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 4, balance: 4000, icon: '\uD83D\uDCC8' },
          { type: 'Voluntary Savings', gl: '2010-02', balance: 3200, monthlyPledge: 500, icon: '\uD83D\uDCB0' }
        ],
        loanLimit: 55350, activeLoan: 0, loanBalance: 0, totalBalance: 25650
      },
      {
        id: 'VTX0018020', name: 'Selamawit Girma Kebede', phone: '0922334455', fan: 'FAN-4821-7730',
        hasPhoto: true, hasSig: true, status: 'verified', kyc: 'Verified',
        photo: 'https://randomuser.me/api/portraits/women/44.jpg',
        gender: 'Female', dob: 'July 22, 1992', age: 32,
        region: 'Addis Ababa', woreda: 'Kirkos Sub-City, Woreda 02', kebele: 'Kebele 10',
        address: 'Kirkos Sub-City, Woreda 02, Kebele 10, Addis Ababa',
        idType: 'Fayda NID', memberNumber: 'VTX0018020',
        joinDate: 'Sep 28, 2026', payMethod: 'CBE Birr',
        branch: 'Bole Main', desk: '#02',
        nominee: 'Girma Kebede (Father) \u00b7 0911778833',
        occupation: 'Nurse', employer: 'Black Lion Hospital',
        bal: 24200,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 24200, monthlyPledge: 2000, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 4, balance: 4000, icon: '\uD83D\uDCC8' },
          { type: 'Kids Savings', gl: '2010-04', balance: 7500, monthlyPledge: 300, icon: '\u2B50' }
        ],
        loanLimit: 72600, activeLoan: 1, loanBalance: 15000, totalBalance: 35700
      },
      {
        id: 'VTX0018019', name: 'Dawit Yohannes Mengistu', phone: '0933445566', fan: 'Manual Passport',
        hasPhoto: true, hasSig: false, status: 'pending', kyc: 'Pending',
        photo: 'https://randomuser.me/api/portraits/men/55.jpg',
        gender: 'Male', dob: 'Nov 03, 1985', age: 39,
        region: 'Oromia', woreda: 'Lemu-Bilbilo District', kebele: 'Kebele 02',
        address: 'Asela Town, Lemu-Bilbilo District, Arsi Zone, Oromia',
        idType: 'Manual (Passport)', memberNumber: 'VTX0018019',
        joinDate: 'Nov 02, 2026', payMethod: 'Branch Cash Desk',
        branch: 'Bole Main', desk: '#03',
        nominee: 'Almaz Yohannes (Spouse) \u00b7 0988001122',
        occupation: 'Farmer', employer: 'Self-Employed',
        bal: 5200,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 5200, monthlyPledge: 800, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 2, balance: 2000, icon: '\uD83D\uDCC8' }
        ],
        loanLimit: 15600, activeLoan: 0, loanBalance: 0, totalBalance: 7200
      },
      {
        id: 'VTX0018018', name: 'Meron Tadesse Wolde', phone: '0944556677', fan: 'FAN-7102-3391',
        hasPhoto: false, hasSig: true, status: 'kyc_waiting', kyc: 'KYC Waiting',
        photo: 'https://randomuser.me/api/portraits/women/68.jpg',
        gender: 'Female', dob: 'Feb 17, 1995', age: 29,
        region: 'Addis Ababa', woreda: 'Yeka Sub-City, Woreda 11', kebele: 'Kebele 04',
        address: 'Yeka Sub-City, Woreda 11, Kebele 04, Addis Ababa',
        idType: 'Fayda NID', memberNumber: 'VTX0018018',
        joinDate: 'Nov 10, 2026', payMethod: 'Awash Birr',
        branch: 'Bole Main', desk: '#01',
        nominee: 'Tadesse Wolde (Brother) \u00b7 0922991100',
        occupation: 'Teacher', employer: 'Addis Ababa Education Bureau',
        bal: 9800,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 9800, monthlyPledge: 1000, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 3, balance: 3000, icon: '\uD83D\uDCC8' }
        ],
        loanLimit: 29400, activeLoan: 0, loanBalance: 0, totalBalance: 12800
      },
      {
        id: 'VTX0018017', name: 'Tigist Hailemariam', phone: '0955667788', fan: 'Manual Kebele',
        hasPhoto: false, hasSig: false, status: 'pending', kyc: 'Pending',
        photo: 'https://randomuser.me/api/portraits/women/22.jpg',
        gender: 'Female', dob: 'Apr 09, 1998', age: 26,
        region: 'Addis Ababa', woreda: 'Nifas Silk-Lafto, Woreda 07', kebele: 'Kebele 03',
        address: 'Nifas Silk-Lafto Sub-City, Woreda 07, Kebele 03, Addis Ababa',
        idType: 'Manual (Kebele ID)', memberNumber: 'VTX0018017',
        joinDate: 'Nov 15, 2026', payMethod: 'Dashen/Amole',
        branch: 'Bole Main', desk: '#04',
        nominee: 'Hailemariam Girma (Father) \u00b7 0911334455',
        occupation: 'Student', employer: 'Addis Ababa University',
        bal: 2100,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 2100, monthlyPledge: 300, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 1, balance: 1000, icon: '\uD83D\uDCC8' }
        ],
        loanLimit: 6300, activeLoan: 0, loanBalance: 0, totalBalance: 3100
      },
      {
        id: 'VTX0018016', name: 'Yohannes Assefa Tilahun', phone: '0966778899', fan: 'FAN-5519-8824',
        hasPhoto: true, hasSig: true, status: 'verified', kyc: 'Verified',
        photo: 'https://randomuser.me/api/portraits/men/76.jpg',
        gender: 'Male', dob: 'Aug 30, 1980', age: 44,
        region: 'Addis Ababa', woreda: 'Arada Sub-City, Woreda 01', kebele: 'Kebele 09',
        address: 'Arada Sub-City, Woreda 01, Kebele 09, Addis Ababa',
        idType: 'Fayda NID', memberNumber: 'VTX0018016',
        joinDate: 'Aug 20, 2026', payMethod: 'Telebirr SuperApp',
        branch: 'Bole Main', desk: '#02',
        nominee: 'Hiwot Assefa (Spouse) \u00b7 0977112200',
        occupation: 'Accountant', employer: 'Commercial Bank of Ethiopia',
        bal: 41000,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 41000, monthlyPledge: 3000, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 8, balance: 8000, icon: '\uD83D\uDCC8' },
          { type: 'Fixed Deposit', gl: '2010-05', balance: 50000, term: '12 months', icon: '\uD83D\uDD12' }
        ],
        loanLimit: 123000, activeLoan: 1, loanBalance: 42000, totalBalance: 99000
      },
      {
        id: 'VTX0018015', name: 'Bereket Solomon Tadesse', phone: '0977889900', fan: 'Manual Kebele',
        hasPhoto: true, hasSig: false, status: 'kyc_waiting', kyc: 'KYC Waiting',
        photo: 'https://randomuser.me/api/portraits/men/41.jpg',
        gender: 'Male', dob: 'Dec 25, 1991', age: 33,
        region: 'SNNPR', woreda: 'Hawassa City, Tabor Sub-City', kebele: 'Kebele 05',
        address: 'Tabor Sub-City, Kebele 05, Hawassa, SNNPR',
        idType: 'Manual (Kebele ID)', memberNumber: 'VTX0018015',
        joinDate: 'Nov 18, 2026', payMethod: 'CBE Bank Transfer',
        branch: 'Bole Main', desk: '#03',
        nominee: 'Eden Solomon (Sister) \u00b7 0944990011',
        occupation: 'Merchant', employer: 'Self-Employed',
        bal: 8750,
        accounts: [
          { type: 'Compulsory Savings', gl: '2010-01', balance: 8750, monthlyPledge: 1200, icon: '\uD83C\uDFE6' },
          { type: 'Share Capital', gl: '3010-01', shares: 3, balance: 3000, icon: '\uD83D\uDCC8' }
        ],
        loanLimit: 26250, activeLoan: 0, loanBalance: 0, totalBalance: 11750
      }
    ];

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

    function quickFixCustomer(id) {
      const c = REG_CUSTOMERS.find(x => x.id === id);
      if (!c) return;
      if (!c.hasPhoto) {
        c.hasPhoto = true;
        showModuleNotice(`Photo uploaded for ${c.name}`);
      } else if (!c.hasSig) {
        c.hasSig = true;
        showModuleNotice(`Signature captured for ${c.name}`);
      } else if (c.status !== 'verified') {
        c.status = 'verified';
        c.kyc = 'Verified';
        showModuleNotice(`${c.name} KYC Verified`);
      } else {
        viewDemoMember(c.name, c.id);
      }
      renderRegCustomerTable();
    }

    function runCustomerOp(msg) {
      showModuleNotice(msg);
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

    function handleImportPhones() {
      const raw = ($('#importPhonesText')?.value || '').trim();
      const phones = raw.split(/[\r\n,;]+/).map(s => s.trim()).filter(Boolean);
      const resEl = $('#importPhonesResult');
      if (!phones.length) {
        showModuleNotice('Please enter or upload at least one phone number');
        return;
      }
      if (resEl) {
        resEl.hidden = false;
        resEl.textContent = `✓ Successfully queued ${phones.length} customer phone number(s) for onboarding & SMS invite.`;
      }
      showModuleNotice(`Imported ${phones.length} customer phone(s)`);
    }

    /* ===== PAYMENT OPERATIONS (11 MODULES) ===== */
    const PAY_TRXNS = [
      { ref: 'TXN-90412', type: 'Deposit', member: 'VTX0018021 (Savings)', ch: 'Telebirr SuperApp', amt: 2200, status: 'Completed' },
      { ref: 'TXN-90411', type: 'Withdraw', member: 'VTX0018020 (Voluntary)', ch: 'Branch Cash Desk', amt: 15000, status: 'Needs Auth' },
      { ref: 'TXN-90410', type: 'Back Date Posting', member: 'VTX0018019 (GL 2010)', ch: 'Manual Voucher', amt: 4500, status: 'Needs Auth' },
      { ref: 'TXN-90409', type: 'Deposit', member: 'VTX0018018 (Shares)', ch: 'CBE Birr', amt: 3000, status: 'Pending' },
      { ref: 'TXN-90408', type: 'Transfer', member: 'VTX0018016 → 8017', ch: 'Internal CBS', amt: 1800, status: 'Pending' }
    ];

    const BRANCH_CLAIMS = [
      { ref: 'CLM-2041', route: 'Bole Main → Kazanchis #01', amt: 25000, status: 'Open' },
      { ref: 'CLM-2040', route: 'Piassa #03 → Bole Main', amt: 12500, status: 'Settled' }
    ];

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
      const amt = parseInt($('#wdAmt')?.value, 10) || 0;
      if (amt <= 0) {
        showModuleNotice('Enter a valid withdrawal amount');
        return;
      }
      const bal = custObj.bal || 18450;
      if (amt > bal) {
        showModuleNotice(`Insufficient balance (Available: ETB ${bal.toLocaleString()})`);
        return;
      }
      submitPayAction('Withdraw', false);
    }

    function submitPayAction(type, isApproved) {
      let member = '', ch = 'Internal CBS', amt = 1000, status = 'Completed';
      let custObj = null, prevBal = 0, newBal = 0;

      if (type === 'Deposit') {
        custObj = activeLookups.depAcctPreview;
        if (!custObj) {
          showModuleNotice('Please enter Account Number and click Lookup first');
          return;
        }
        prevBal = custObj.bal || 18450;
        amt = parseInt($('#depAmt')?.value, 10) || 0;
        if (amt <= 0) { showModuleNotice('Enter a valid deposit amount'); return; }
        newBal = prevBal + amt;
        custObj.bal = newBal;
        member = `${custObj.name} (${custObj.id})`;
        ch = $('#depCh')?.value || 'Telebirr SuperApp';
        lookupPayAccount('depMem', 'depAcctPreview');
      } else if (type === 'Withdraw') {
        custObj = activeLookups.wdAcctPreview;
        if (!custObj) {
          showModuleNotice('Please enter Account Number and click Lookup first');
          return;
        }
        prevBal = custObj.bal || 24200;
        amt = parseInt($('#wdAmt')?.value, 10) || 0;
        if (!isApproved) {
          status = 'Needs Auth';
          newBal = prevBal;
        } else {
          newBal = Math.max(0, prevBal - amt);
          custObj.bal = newBal;
          lookupPayAccount('wdMem', 'wdAcctPreview');
        }
        member = `${custObj.name} (${custObj.id})`;
        ch = $('#wdCh')?.value || 'Branch Cash Desk';
      } else if (type === 'Back Date Posting') {
        member = `${$('#bdMem')?.value || 'GL 1020-04'} (${$('#bdDate')?.value || ''})`;
        ch = 'Back-Date Voucher';
        amt = parseInt($('#bdAmt')?.value, 10) || 1000;
        status = 'Needs Auth';
      } else if (type === 'Transfer') {
        const sender = activeLookups.trSenderPreview;
        const receiver = activeLookups.trReceiverPreview;
        if (!sender || !receiver) {
          showModuleNotice('Please lookup both Sender and Receiver accounts first');
          return;
        }
        prevBal = sender.bal || 18450;
        amt = parseInt($('#trAmt')?.value, 10) || 0;
        if (amt <= 0 || amt > prevBal) {
          showModuleNotice('Invalid transfer amount or insufficient sender balance');
          return;
        }
        newBal = prevBal - amt;
        sender.bal = newBal;
        receiver.bal = (receiver.bal || 12000) + amt;
        member = `${sender.name} (${sender.id}) → ${receiver.name} (${receiver.id})`;
        ch = 'Internal CBS';
        lookupPayAccount('trFrom', 'trSenderPreview');
        lookupPayAccount('trTo', 'trReceiverPreview');
      }
      const ref = 'TXN-' + Math.floor(90500 + Math.random() * 9000);
      PAY_TRXNS.unshift({ ref, type, member, ch, amt, status });
      renderPayTables();
      if (type === 'Withdraw' && status === 'Needs Auth') {
        pendingWdTrxn = { ref, type, member, ch, amt, status, prevBal, newBal };
        const btn = $('#btnWdRequest');
        if (btn) {
          btn.disabled = true;
          btn.textContent = 'Auth Loading... (Waiting for Authorization)';
          btn.style.background = '#F59E0B';
          btn.style.color = '#fff';
        }
      }
      showModuleNotice(`${type} (${ref}) — ${status}`);
      showPayReceipt({ ref, type, member, ch, amt, status, prevBal, newBal });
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
      $('#recTeller').textContent = (typeof staffOfficer !== 'undefined' ? staffOfficer.name : 'Selam Tesfaye');
      const pill = $('#recStatusPill');
      if (pill) {
        pill.textContent = r.status.toUpperCase();
        pill.className = 'dash-status-pill ' + (r.status === 'Completed' ? 'ok' : 'review');
      }
      m.hidden = false;
    }

    function authorizePayTrxn(ref, approve) {
      const t = PAY_TRXNS.find(x => x.ref === ref);
      if (!t) return;
      t.status = approve ? 'Completed' : 'Rejected';
      let prevBal = 0, newBal = 0;
      if (approve && t.type === 'Withdraw') {
        const idMatch = (t.member || '').match(/\(([^)]+)\)/);
        const memId = idMatch ? idMatch[1] : '';
        const custObj = (typeof CBS_MEMBERS !== 'undefined' ? CBS_MEMBERS : []).find(c => c.id === memId || c.memberNumber === memId) || activeLookups.wdAcctPreview;
        if (custObj) {
          prevBal = custObj.bal || 0;
          newBal = Math.max(0, prevBal - (t.amt || 0));
          custObj.bal = newBal;
          if (activeLookups.wdAcctPreview && activeLookups.wdAcctPreview.id === custObj.id) {
            lookupPayAccount('wdMem', 'wdAcctPreview');
          }
        }
      }
      renderPayTables();
      showModuleNotice(`${ref} ${approve ? 'Authorized & Posted' : 'Rejected'}`);
      if (pendingWdTrxn && pendingWdTrxn.ref === ref) {
        if (approve) {
          pendingWdTrxn.status = 'Completed';
          pendingWdTrxn.prevBal = prevBal;
          pendingWdTrxn.newBal = newBal;
          const btn = $('#btnWdRequest');
          if (btn) {
            btn.disabled = false;
            btn.textContent = 'Authorized — Print Receipt';
            btn.style.background = 'var(--acc)';
            btn.style.color = '#fff';
            btn.onclick = printAuthorizedWd;
          }
        } else {
          resetWdBtn();
        }
      }
      if (approve) {
        showPayReceipt({ ref: t.ref, type: t.type, member: t.member, ch: t.ch || 'Branch Cash Desk', amt: t.amt, status: 'Completed', prevBal, newBal });
      }
    }

    function completePendingTrxn(ref) {
      const t = PAY_TRXNS.find(x => x.ref === ref);
      if (!t) return;
      t.status = 'Completed';
      renderPayTables();
      showModuleNotice(`${ref} Cleared & Completed`);
    }

    function postDopBatch() {
      const pill = $('#dopStatusPill');
      if (pill) pill.textContent = 'DOP Reconciled';
      showModuleNotice('DOP Daily Operational Posting Reconciled');
    }

    function submitBranchClaim() {
      const br = $('#clBranch')?.value || 'Kazanchis #01';
      const amt = parseInt($('#clAmt')?.value, 10) || 5000;
      const ref = 'CLM-' + Math.floor(2042 + Math.random() * 900);
      BRANCH_CLAIMS.unshift({ ref, route: `Bole Main → ${br}`, amt, status: 'Open' });
      renderPayTables();
      showModuleNotice(`Branch Claim ${ref} Raised`);
    }

    function settleClaim(ref) {
      const c = BRANCH_CLAIMS.find(x => x.ref === ref);
      if (!c) return;
      c.status = 'Settled';
      renderPayTables();
      showModuleNotice(`Claim ${ref} Settled`);
    }

    const PAY_TILLS = [
      { name: 'Main Vault Bole', acc: '100023564', status: 'OPEN', date: 'Nov 26, 2026', by: 'You', bal: 177500, deb: 32500, cred: 60000 },
      { name: 'Siinqee / CBE Clearing Till', acc: '1001', status: 'CLOSED', date: 'Nov 26, 2026', by: 'You', bal: 74950, deb: 500, cred: 50 },
      { name: 'Telebirr Merchant #8820', acc: '1020-04', status: 'OPEN', date: 'Nov 26, 2026', by: 'You', bal: 264000, deb: 12000, cred: 276000 }
    ];

    const MASS_ROWS = [
      { acc: 'VTX0018021', name: 'Abebe Bikila Desta', amt: 1500 },
      { acc: 'VTX0018020', name: 'Selamawit Girma Kebede', amt: 2000 }
    ];

    const PAY_CATEGORIES = [
      ['Customer Deposits', 'Customer deposits into savings accounts', 'Deposit'],
      ['Manual Deposits/Credits', 'Direct deposits into General Ledger (GL)', 'Deposit'],
      ['Customer Withdrawals', 'Customer withdrawals from member accounts', 'Withdraw'],
      ['Manual Withdrawals/Debits', 'Teller withdrawals directly from GL accounts', 'Withdraw'],
      ['Share Withdrawals', 'Withdrawals of shares from customer accounts', 'Withdraw'],
      ['Account Transfers', 'Move funds between customer accounts', 'Transfer'],
      ['Share Transfers', 'Transfer shares between member accounts', 'Transfer'],
      ['Mass Transfers', 'One-to-many or many-to-one GL & member batches', 'Mass Transfer'],
      ['Incoming Claims', 'Transfer funds from another branch GL', 'Branch Claim'],
      ['Outgoing Claims', 'Claim obligation owed by another branch GL', 'Branch Claim'],
      ['Payment Voucher', 'Outgoing branch disbursement voucher', 'Back Date Posting'],
      ['Receipt Voucher', 'Incoming branch collection voucher', 'Deposit']
    ];

    function switchInnerTab(btn, stateKey, label) {
      const wrap = btn.closest('.pay-inner-tabs');
      if (wrap) wrap.querySelectorAll('.pay-inner-tab').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      if (stateKey === 'depMode' && $('#depFormHeading')) $('#depFormHeading').textContent = label.toUpperCase() + ' FORM';
    }

    function buildMemberAvatarSvg(name, bgHex) {
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="120" height="120" viewBox="0 0 120 120"><rect width="120" height="120" rx="22" fill="${bgHex}"/><circle cx="60" cy="44" r="21" fill="#FDE68A"/><path d="M24 112c4-24 20-34 36-34s32 10 36 34" fill="#FFFFFF" opacity="0.92"/><circle cx="53" cy="42" r="2.5" fill="#1E293B"/><circle cx="67" cy="42" r="2.5" fill="#1E293B"/><path d="M54 51q6 5 12 0" stroke="#92400E" stroke-width="2.2" fill="none" stroke-linecap="round"/></svg>`;
      return 'data:image/svg+xml;utf8,' + encodeURIComponent(svg);
    }

    function matchPayCustomer(c, q, mode) {
      const accShort = ('1000' + c.id.slice(-4)).toLowerCase();
      const accSav = ('sav-1000-' + c.id.slice(-4)).toLowerCase();
      const id = (c.id || '').toLowerCase();
      const name = (c.name || '').toLowerCase();
      const phone = (c.phone || '').toLowerCase();
      const fan = (c.fan || '').toLowerCase();
      if (mode === 'account') return id.includes(q) || accShort.includes(q) || accSav.includes(q);
      if (mode === 'name') return name.includes(q);
      if (mode === 'phone') return phone.includes(q);
      if (mode === 'fan') return fan.includes(q);
      return id.includes(q) || accShort.includes(q) || accSav.includes(q) || name.includes(q) || phone.includes(q) || fan.includes(q);
    }

    function updatePaySearchPlaceholder(inputId, modeId) {
      const inp = $('#' + inputId);
      const mode = $('#' + modeId)?.value || 'all';
      if (!inp) return;
      const placeholders = {
        all: 'Search by Acc No, Name, Phone, or Fayda...',
        account: 'Enter Account No or Member ID (e.g. VTX0018021 or 10008021)...',
        name: 'Enter Customer Name (e.g. Abebe, Selamawit)...',
        phone: 'Enter Phone Number (e.g. 0911223344)...',
        fan: 'Enter Fayda / NID (e.g. FAN-9284)...'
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
        const accNum = 'SAV-1000-' + c.id.slice(-4);
        const bal = (c.totalBalance || c.bal || 0).toLocaleString();
        return `<div class="pay-search-item" onclick="selectPaySearchResult('${inputId}','${previewId}','${resultsId}','${c.id}')">
          <div class="pay-search-item-main">
            <div class="pay-search-item-name">${esc(c.name)}</div>
            <div class="pay-search-item-meta">${esc(c.id)} &bull; ${esc(accNum)} &bull; ${esc(c.phone)} &bull; ${esc(c.fan || '')}</div>
          </div>
          <div class="pay-search-item-bal">ETB ${bal}</div>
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
          <div style="font-size:12px;line-height:1.6">Search by Account No, Name, Phone, or Fayda ID<br><span style="opacity:0.7">e.g. <b>VTX0018021</b>, <b>Abebe</b>, <b>0922334455</b></span></div>
        </div>`;
        return;
      }

      const found = REG_CUSTOMERS.find(c => matchPayCustomer(c, q, mode));

      if (!found) {
        delete activeLookups[previewId];
        box.innerHTML = `<div style="text-align:center;padding:24px 16px">
          <div style="font-size:32px;margin-bottom:8px">&#10060;</div>
          <div style="font-weight:800;color:#DC2626;margin-bottom:4px;font-size:14px">Account Not Found</div>
          <div style="font-size:12px;color:var(--mut)">No customer matched <b>"${esc(q)}"</b>.<br>Try <b>VTX0018021</b>, <b>Abebe</b>, or <b>0944556677</b>.</div>
        </div>`;
        return;
      }

      activeLookups[previewId] = found;
      if (!found.bal) found.bal = 0;
      const accNum = 'SAV-1000-' + found.id.slice(-4);
      const totalAcc = found.totalBalance || found.bal;
      const kycColor = found.status === 'verified' ? '#00C864' : found.status === 'kyc_waiting' ? '#F59E0B' : '#94A3B8';
      const kycBg = found.status === 'verified' ? 'rgba(0,200,100,0.16)' : found.status === 'kyc_waiting' ? 'rgba(245,158,11,0.16)' : 'rgba(255,255,255,0.12)';
      const initials = esc(found.name).split(' ').map(w => w[0]).join('').slice(0, 2).toUpperCase();
      const accRows = (found.accounts || []).map(a => {
        const pct = (found.totalBalance && found.totalBalance > 0) ? Math.min(100, Math.round((a.balance / found.totalBalance) * 100)) : 0;
        const shareText = a.shares ? ` &bull; ${a.shares} shares` : '';
        const pledgeText = a.monthlyPledge
          ? `<span style="font-size:10.5px;color:var(--mut)">Monthly: ETB ${a.monthlyPledge.toLocaleString()}</span>`
          : (a.term ? `<span style="font-size:10.5px;color:var(--mut)">Term: ${a.term}</span>` : '');
        return `<div style="padding:10px 12px;background:#F8FAFA;border-radius:10px;border:1px solid rgba(21,79,75,0.08);margin-bottom:6px">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;margin-bottom:6px">
            <div style="min-width:0">
              <div style="font-size:12px;font-weight:700;color:var(--ink)">${a.type}</div>
              <div style="font-size:10.5px;color:var(--mut);margin-top:1px">GL ${a.gl}${shareText}</div>
            </div>
            <div style="text-align:right;flex-shrink:0">
              <div style="font-weight:700;font-size:13px;color:var(--pri);font-family:'Space Grotesk'">ETB ${a.balance.toLocaleString()}</div>
              ${pledgeText}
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
                <div style="font-size:11px;color:rgba(255,255,255,0.65)">${esc(found.gender || '')} &bull; Age ${found.age || ''} &bull; Joined ${esc(found.joinDate || '')}</div>
              </div>
            </div>
          </div>

          <!-- KPI Strip -->
          <div style="display:grid;grid-template-columns:1fr 1fr 1fr;background:#F6F9F8;border-bottom:1px solid rgba(21,79,75,0.08)">
            <div style="padding:16px 22px;border-right:1px solid rgba(21,79,75,0.08)">
              <div style="font-size:10px;color:var(--mut);font-weight:600;text-transform:uppercase;letter-spacing:0.6px;margin-bottom:4px">Total Balance</div>
              <div style="font-size:15px;font-weight:700;color:var(--pri);font-family:'Space Grotesk'">ETB ${totalAcc.toLocaleString()}</div>
            </div>
            <div style="padding:16px 22px;border-right:1px solid rgba(21,79,75,0.08)">
              <div style="font-size:10px;color:var(--mut);font-weight:600;text-transform:uppercase;letter-spacing:0.6px;margin-bottom:4px">Loan Limit</div>
              <div style="font-size:15px;font-weight:700;color:var(--ink);font-family:'Space Grotesk'">ETB ${(found.loanLimit || 0).toLocaleString()}</div>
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
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.dob || 'N/A')}</div>
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Phone</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink);font-family:'Space Grotesk'">${esc(found.phone)}</div>
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Occupation</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.occupation || 'N/A')}</div>
                ${found.employer ? `<div style="color:var(--mut);font-size:10.5px">${esc(found.employer)}</div>` : ''}
              </div>
              <div>
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Region</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.region || 'N/A')}</div>
                ${found.woreda ? `<div style="color:var(--mut);font-size:10.5px">${esc(found.woreda)}</div>` : ''}
              </div>
              <div style="grid-column:1/-1">
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Full Address</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.address || 'N/A')}</div>
              </div>
              <div style="grid-column:1/-1">
                <div style="color:var(--mut);font-size:10px;font-weight:600;text-transform:uppercase;letter-spacing:0.4px;margin-bottom:2px">Nominee / Emergency Contact</div>
                <div style="font-size:12px;font-weight:600;color:var(--ink)">${esc(found.nominee || 'Not Provided')}</div>
              </div>
            </div>

            <!-- Account Portfolio -->
            <div style="margin-bottom:22px">
              <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase;letter-spacing:0.8px;margin-bottom:12px">Account Portfolio</div>
              ${accRows}
            </div>

            <!-- Registration & Verification Footer -->
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;padding-top:18px;border-top:1px solid rgba(21,79,75,0.08)">
              <div style="padding:8px 10px;background:#F6F9F8;border-radius:8px">
                <div style="color:var(--mut);font-size:10px;font-weight:600;margin-bottom:2px">Registration Method</div>
                <div style="font-size:12px;font-weight:700;color:var(--ink)">${esc(found.payMethod || 'N/A')}</div>
              </div>
              <div style="padding:8px 10px;background:#F6F9F8;border-radius:8px">
                <div style="color:var(--mut);font-size:10px;font-weight:600;margin-bottom:2px">Branch / Desk</div>
                <div style="font-size:12px;font-weight:700;color:var(--ink)">${esc(found.branch || 'Bole Main')} &bull; Desk ${esc(found.desk || '#01')}</div>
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
          : `<div style="margin-top:8px;padding:10px 14px;background:#fff;border-radius:8px;border:1px solid rgba(21,79,75,0.12);display:flex;align-items:center;justify-content:space-between;gap:12px">
                      <svg width="180" height="42" viewBox="0 0 180 42" fill="none" xmlns="http://www.w3.org/2000/svg" style="flex-shrink:0">
                        <path d="M8 31C16 10 24 5 28 22C31 35 39 10 47 19C53 26 59 14 68 20C74 24 80 16 89 21C98 26 108 13 120 20C130 26 144 17 168 19" stroke="#0C3433" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
                        <path d="M22 36C54 32 104 31 162 32" stroke="#154F4B" stroke-width="1.2" stroke-linecap="round" opacity="0.45"/>
                      </svg>
                      <span style="font-size:10px;font-weight:600;color:var(--pri);text-transform:uppercase;letter-spacing:0.6px;opacity:0.75">Verified</span>
                    </div>`) : ''}
              </div>
              <div style="grid-column:1/-1;display:flex;align-items:center;gap:7px;padding:9px 12px;border-radius:8px;background:${found.hasPhoto ? '#EBF4F3' : '#FFF7ED'};color:${found.hasPhoto ? '#154F4B' : '#B45309'}">
                <span style="display:inline-flex;flex-shrink:0">${found.hasPhoto ? checkSvg : warnSvg}</span>
                <div style="font-weight:700;font-size:11.5px;line-height:1.2">${found.hasPhoto ? 'Photo Verified' : 'Photo Missing'}</div>
              </div>
            </div>

          </div>
        </div>
      `;
    }
    function filterTills(q) {
      renderTillList((q || '').trim().toLowerCase());
    }

    function renderTillList(q = '') {
      const host = $('#payTillList');
      if (!host) return;
      host.innerHTML = PAY_TILLS.filter(t => !q || t.name.toLowerCase().includes(q)).map((t, i) => `
        <div class="pay-till-card">
          <div>
            <div style="font-size:14px;font-weight:800;color:var(--ink)">${esc(t.name)}</div>
            <div style="font-size:11.5px;color:var(--mut)">ACCOUNT NO. <b>${esc(t.acc)}</b> · <span class="dash-status-pill ${t.status === 'OPEN' ? 'ok' : 'review'}">${t.status}</span></div>
            <div style="font-size:11px;color:var(--mut);margin-top:3px">Date: ${t.date} · Booked by <b>${t.by}</b></div>
          </div>
          <div class="pay-till-metrics">
            <div><span style="display:block;font-size:10px;color:var(--mut)">CURRENCY</span><b>ETB</b></div>
            <div><span style="display:block;font-size:10px;color:var(--mut)">BALANCE</span><b>${t.bal.toLocaleString()}</b></div>
            <div><span style="display:block;font-size:10px;color:var(--mut)">DEBITS</span><b>${t.deb.toLocaleString()}</b></div>
            <div><span style="display:block;font-size:10px;color:var(--mut)">CREDITS</span><b>${t.cred.toLocaleString()}</b></div>
            <button type="button" class="btn ${t.status === 'OPEN' ? '' : 'p'}" style="padding:7px 14px;font-size:12px" onclick="toggleTill(${i})">${t.status === 'OPEN' ? 'Close' : 'Reopen'}</button>
          </div>
        </div>
      `).join('');
    }

    function toggleTill(idx) {
      const t = PAY_TILLS[idx];
      if (!t) return;
      t.status = t.status === 'OPEN' ? 'CLOSED' : 'OPEN';
      renderTillList();
      showModuleNotice(`${t.name} is now ${t.status}`);
    }

    function openNewTill() {
      PAY_TILLS.push({ name: 'Bole Express Till #' + (PAY_TILLS.length + 1), acc: '100' + (PAY_TILLS.length + 2), status: 'OPEN', date: 'Nov 26, 2026', by: 'You', bal: 50000, deb: 0, cred: 0 });
      renderTillList();
      showModuleNotice('New Teller Till Opened');
    }

    function renderMassRows() {
      const host = $('#massRowsContainer');
      if (!host) return;
      host.innerHTML = MASS_ROWS.map((r, i) => `
        <div style="display:grid;grid-template-columns:1fr 1.2fr 0.7fr auto;gap:8px;align-items:center">
          <input class="pay-input" value="${esc(r.acc)}" onchange="MASS_ROWS[${i}].acc=this.value" placeholder="Account No.">
          <input class="pay-input" value="${esc(r.name)}" onchange="MASS_ROWS[${i}].name=this.value" placeholder="Account / GL Name">
          <input class="pay-input" type="number" value="${r.amt}" onchange="MASS_ROWS[${i}].amt=parseInt(this.value,10)||0" placeholder="Amount">
          <button type="button" class="btn" style="padding:8px 11px;color:#DC2626" onclick="MASS_ROWS.splice(${i},1);renderMassRows()">✕</button>
        </div>
      `).join('');
    }

    function addMassRow() {
      MASS_ROWS.push({ acc: 'VTX0018018', name: 'Meron Tadesse Wolde', amt: 1000 });
      renderMassRows();
    }

    function clearMassRows() {
      MASS_ROWS.length = 0;
      renderMassRows();
    }

    function submitMassTransfer() {
      const title = $('#massTitle')?.value || 'Mass Batch';
      const total = MASS_ROWS.reduce((s, r) => s + (parseInt(r.amt, 10) || 0), 0);
      if (!MASS_ROWS.length) { showModuleNotice('Add at least one row to post batch'); return; }
      const ref = 'MASS-' + Math.floor(1000 + Math.random() * 9000);
      PAY_TRXNS.unshift({ ref, type: 'Mass Transfer', member: `${title} (${MASS_ROWS.length} accts)`, ch: 'GL Clearing', amt: total, status: 'Completed' });
      renderPayTables();
      showModuleNotice(`Mass Batch ${ref} Posted (${MASS_ROWS.length} accounts · ETB ${total.toLocaleString()})`);
      openPayTab('trxns');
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
        authGrid.innerHTML = PAY_CATEGORIES.slice(0, 6).map(([title, desc], idx) => `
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
      renderTillList();
      renderMassRows();
      renderPayCatGrids();
      const authList = PAY_TRXNS.filter(t => t.status === 'Needs Auth');
      const pendList = PAY_TRXNS.filter(t => t.status === 'Pending');
      if ($('#payAuthCount')) $('#payAuthCount').textContent = authList.length;
      if ($('#payPendCount')) $('#payPendCount').textContent = pendList.length;
      if ($('#payOverviewAuthVal')) $('#payOverviewAuthVal').textContent = `${authList.length} Trxns`;

      const trTbody = $('#payTrxnsTbody');
      if (trTbody) {
        const list = trxnFilterType ? PAY_TRXNS.filter(t => t.type.toLowerCase().includes(trxnFilterType.toLowerCase())) : PAY_TRXNS;
        trTbody.innerHTML = list.map(t => {
          const pill = t.status === 'Completed' ? 'ok' : 'review';
          return `<tr><td><span class="cbs-code-chip">${esc(t.ref)}</span></td><td><b>${esc(t.type)}</b></td><td>${esc(t.member)}</td><td>${esc(t.ch)}</td><td><b>ETB ${t.amt.toLocaleString()}</b></td><td><span class="dash-status-pill ${pill}">${esc(t.status)}</span></td></tr>`;
        }).join('');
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
              <button type="button" class="btn-table-action" onclick="completePendingTrxn('${esc(t.ref)}')">Complete</button>
            </td>
          </tr>`).join('') : `<tr><td colspan="6" style="text-align:center;padding:20px;color:var(--mut)">No pending transactions.</td></tr>`;
      }

      const clTbody = $('#payClaimsTbody');
      if (clTbody) {
        clTbody.innerHTML = BRANCH_CLAIMS.map(c => `
          <tr>
            <td><span class="cbs-code-chip">${esc(c.ref)}</span></td>
            <td><b>${esc(c.route)}</b></td>
            <td><b>ETB ${c.amt.toLocaleString()}</b></td>
            <td><span class="dash-status-pill ${c.status === 'Settled' ? 'ok' : 'review'}">${esc(c.status)}</span></td>
            <td style="text-align:right">${c.status === 'Open' ? `<button type="button" class="btn-table-action" onclick="settleClaim('${esc(c.ref)}')">Settle</button>` : '—'}</td>
          </tr>`).join('');
      }
    }

    function switchSettingsTab(tab, btn) {
      document.querySelectorAll('#settingsConfig .module-tab-btn').forEach(b => b.classList.remove('active'));
      if (btn) btn.classList.add('active');
      const coa = $('#settingsTabCoa'), prod = $('#settingsTabProducts'), batch = $('#settingsTabBatch');
      if (coa) coa.hidden = (tab !== 'coa');
      if (prod) prod.hidden = (tab !== 'products');
      if (batch) batch.hidden = (tab !== 'batch');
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

    function filterDashTable(ch, btn) {
      document.querySelectorAll('.dash-filter-btn').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      document.querySelectorAll('#dashRecentTable tbody tr').forEach(row => {
        if (ch === 'all') {
          row.hidden = false;
        } else {
          row.hidden = row.getAttribute('data-ch') !== ch;
        }
      });
    }

    function viewDemoMember(name, id) {
      const m = $('#cbsMemberModal');
      if (m) {
        $('#modalMemName').textContent = name;
        $('#modalMemId').textContent = id;
        m.hidden = false;
      } else {
        showModuleNotice(`${name} (${id})`);
      }
    }

    function searchDashTable(q) {
      const term = (q || '').trim().toLowerCase();
      document.querySelectorAll('#dashRecentTable tbody tr').forEach(row => {
        row.hidden = term ? !row.textContent.toLowerCase().includes(term) : false;
      });
    }

    function highlightDonut(val, sub) {
      const v = $('#donutCenterVal'), s = $('#donutCenterSub');
      if (v) v.textContent = val;
      if (s) s.textContent = sub;
    }

    function resetDonut() {
      highlightDonut('ETB 18.4M', 'Total Pool');
    }

    const DASH_CHART_DATA = {
      '7d': [
        { lbl: 'Mon', reg: 18, dep: 145, share: '180K' },
        { lbl: 'Tue', reg: 22, dep: 175, share: '220K' },
        { lbl: 'Wed', reg: 19, dep: 160, share: '195K' },
        { lbl: 'Thu', reg: 26, dep: 210, share: '260K' },
        { lbl: 'Fri', reg: 31, dep: 245, share: '310K' },
        { lbl: 'Sat', reg: 24, dep: 195, share: '240K' }
      ],
      '6m': [
        { lbl: 'Jun', reg: 140, dep: 112, share: '1.12M' },
        { lbl: 'Jul', reg: 175, dep: 148, share: '1.48M' },
        { lbl: 'Aug', reg: 205, dep: 180, share: '1.80M' },
        { lbl: 'Sep', reg: 230, dep: 215, share: '2.15M' },
        { lbl: 'Oct', reg: 265, dep: 242, share: '2.42M' },
        { lbl: 'Nov', reg: 295, dep: 280, share: '2.80M' }
      ],
      '1y': [
        { lbl: 'Q1', reg: 420, dep: 360, share: '3.60M' },
        { lbl: 'Q2', reg: 510, dep: 445, share: '4.45M' },
        { lbl: 'Q3', reg: 640, dep: 590, share: '5.90M' },
        { lbl: 'Q4', reg: 790, dep: 745, share: '7.45M' },
        { lbl: 'Q1*', reg: 860, dep: 815, share: '8.15M' },
        { lbl: 'Q2*', reg: 940, dep: 895, share: '8.95M' }
      ]
    };

    function renderDashChart(tf, btn) {
      if (btn) {
        document.querySelectorAll('.dash-tf-btn').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
      }
      const svg = $('#dashGrowthSvg');
      if (!svg) return;
      const data = DASH_CHART_DATA[tf] || DASH_CHART_DATA['6m'];
      const maxVal = Math.max(...data.map(d => Math.max(d.reg, d.dep))) * 1.12;
      const baseLine = 175;
      const chartH = 145;
      const xs = [72, 160, 248, 336, 424, 512];

      let html = `
        <defs>
          <linearGradient id="areaGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#38BDF8" stop-opacity="0.22"/>
            <stop offset="100%" stop-color="#38BDF8" stop-opacity="0.0"/>
          </linearGradient>
          <linearGradient id="regBarGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#154F4B"/>
            <stop offset="100%" stop-color="#154F4B" stop-opacity="0.38"/>
          </linearGradient>
          <linearGradient id="depBarGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#00C864"/>
            <stop offset="100%" stop-color="#00C864" stop-opacity="0.38"/>
          </linearGradient>
        </defs>
        <line x1="42" y1="30" x2="575" y2="30" stroke="#EDF3F2" stroke-dasharray="3 4"/>
        <line x1="42" y1="78" x2="575" y2="78" stroke="#EDF3F2" stroke-dasharray="3 4"/>
        <line x1="42" y1="126" x2="575" y2="126" stroke="#EDF3F2" stroke-dasharray="3 4"/>
        <line x1="42" y1="${baseLine}" x2="575" y2="${baseLine}" stroke="#DDE7E6"/>
        <text x="6" y="34" font-size="10" fill="#8EAAA7" font-weight="600">${Math.round(maxVal)}</text>
        <text x="6" y="82" font-size="10" fill="#8EAAA7" font-weight="600">${Math.round(maxVal * 0.66)}</text>
        <text x="6" y="130" font-size="10" fill="#8EAAA7" font-weight="600">${Math.round(maxVal * 0.33)}</text>
        <text x="24" y="179" font-size="10" fill="#8EAAA7" font-weight="600">0</text>
      `;

      const pts = [];
      data.forEach((d, idx) => {
        const cx = xs[idx];
        const h1 = Math.max(8, (d.reg / maxVal) * chartH);
        const h2 = Math.max(8, (d.dep / maxVal) * chartH);
        const y1 = baseLine - h1;
        const y2 = baseLine - h2;
        const py = Math.min(y1, y2) - 10;
        pts.push([cx, py]);

        html += `
          <g onmouseenter="showChartTip(event, '${d.lbl}', ${d.reg}, '${d.share}')" onmouseleave="hideChartTip()" style="cursor:pointer">
            <rect x="${cx - 17}" y="${y1}" width="14" height="${h1}" rx="7" fill="url(#regBarGrad)" class="chart-bar-anim" style="animation-delay:${idx * 0.06}s"/>
            <rect x="${cx + 3}" y="${y2}" width="14" height="${h2}" rx="7" fill="url(#depBarGrad)" class="chart-bar-anim" style="animation-delay:${idx * 0.06 + 0.04}s"/>
            <text x="${cx}" y="198" text-anchor="middle" font-size="11.5" fill="${idx === data.length - 1 ? '#154F4B' : '#5F7A77'}" font-weight="${idx === data.length - 1 ? '800' : '600'}">${d.lbl}</text>
          </g>
        `;
      });

      let splineD = `M${pts[0][0]},${pts[0][1].toFixed(1)}`;
      for (let i = 0; i < pts.length - 1; i++) {
        const [x0, y0] = pts[i], [x1, y1] = pts[i + 1];
        const mx = ((x0 + x1) / 2).toFixed(1);
        splineD += ` C${mx},${y0.toFixed(1)} ${mx},${y1.toFixed(1)} ${x1},${y1.toFixed(1)}`;
      }
      const areaD = `${splineD} L${pts[pts.length - 1][0]},${baseLine} L${pts[0][0]},${baseLine} Z`;
      html += `<path d="${areaD}" fill="url(#areaGrad)"/>`;
      html += `<path d="${splineD}" fill="none" stroke="#38BDF8" stroke-width="2.5" stroke-linecap="round" class="chart-line-anim"/>`;
      pts.forEach(([px, py], idx) => {
        html += `<circle cx="${px}" cy="${py.toFixed(1)}" r="${idx === pts.length - 1 ? 5.5 : 3.8}" fill="${idx === pts.length - 1 ? '#00C864' : '#38BDF8'}" stroke="#fff" stroke-width="2"/>`;
      });
      svg.innerHTML = html;
    }

    function showChartTip(evt, lbl, reg, share) {
      const tip = $('#dashChartTooltip');
      const stage = evt.currentTarget.closest('.dash-chart-stage');
      if (!tip || !stage) return;
      const rect = stage.getBoundingClientRect();
      const targetRect = evt.currentTarget.getBoundingClientRect();
      tip.innerHTML = `<div style="font-weight:800;color:#53FE7A;margin-bottom:2px">${lbl} Summary</div><div>Registrations: <b>${reg}</b></div><div>Deposits: <b>ETB ${share}</b></div>`;
      tip.style.left = (targetRect.left - rect.left + targetRect.width / 2) + 'px';
      tip.style.top = (targetRect.top - rect.top) + 'px';
      tip.classList.add('show');
    }

    function hideChartTip() {
      const tip = $('#dashChartTooltip');
      if (tip) tip.classList.remove('show');
    }

    function animateDashKpis() {
      document.querySelectorAll('[data-count-to]').forEach(el => {
        const target = parseInt(el.getAttribute('data-count-to'), 10);
        if (!target) return;
        const start = Math.max(0, Math.floor(target * 0.72));
        const t0 = performance.now();
        function step(now) {
          const p = Math.min(1, (now - t0) / 550);
          const curVal = Math.round(start + (target - start) * (1 - Math.pow(1 - p, 3)));
          el.textContent = curVal.toLocaleString();
          if (p < 1) requestAnimationFrame(step);
        }
        requestAnimationFrame(step);
      });
    }

    document.addEventListener('DOMContentLoaded', () => renderDashChart('6m'));

    function signOut() {
      resetAllData();
      view('login');
    }

    let staffOfficer = {
      id: 'VTX-104',
      name: 'Selam Tesfaye (Officer)',
      branch: 'Bole Main Branch'
    };

    function lerr(id, m) {
      const f = $('#' + id).closest('.f');
      f.classList.toggle('bad', !m);
      f.querySelector('.err').textContent = m || '';
      return !m;
    }

    $('#lgo').onclick = async () => {
      const staffInput = ($('#lstaff')?.value || '').trim(),
        branchInput = 'Bole Main Branch',
        pw = ($('#lpw')?.value || '').trim();
      let ok = true;
      ok = lerr('lstaff', staffInput ? '' : 'Staff ID or phone required') && ok;
      ok = lerr('lpw', pw.length >= 4 ? '' : 'Password required (min 4 chars)') && ok;
      if (!ok) return;

      // Set officer profile
      const officerName = staffInput.toUpperCase().includes('VTX') ? 'Selam Tesfaye (Officer)' : staffInput;
      staffOfficer = {
        id: staffInput,
        name: officerName,
        branch: branchInput
      };

      // Update sidebar and workspace with Staff Officer Session
      $('#welcome').innerHTML = `Welcome · እንኳን ደህና መጡ, <b>${esc(staffOfficer.name)}</b><br><span style="font-size:13px;font-weight:500;color:var(--mut)">${esc(staffOfficer.branch)} · Desk Terminal</span>`;
      $('#sidebarUserName').textContent = staffOfficer.name;
      const statusEl = document.querySelector('.user-status');
      if (statusEl) statusEl.textContent = `Staff Officer · ${staffOfficer.branch.split(' ')[0]}`;
      $('#sidebarAvatar').textContent = 'S';
      const cbsName = $('#cbsNavOfficerName');
      if (cbsName) cbsName.textContent = staffOfficer.name;

      view('dashboard');
      renderDashChart('6m');
      animateDashKpis();
    };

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
      if (!FAYDA_API) {
        await new Promise(r => setTimeout(r, 900));
        if (path === '/otp') return { ok: true, txnId: 'demo' };
        if (body.otp !== '123456') return { ok: false, error: 'Wrong OTP · የተሳሳተ ኮድ (demo: 123456)' };
        return {
          ok: true,
          data: {
            name: [{ language: 'amh', value: 'ሰላም ተስፋዬ ከበደ' }, { language: 'eng', value: 'Selam Tesfaye Kebede' }],
            gender: 'Female',
            birthdate: '1994/03/15',
            phone_number: '0911223344',
            email: '',
            address: { region: 'Addis Ababa', zone: 'Bole', woreda: '03' }
          }
        };
      }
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
    const LOAN_FILES = [
      { id: 'LN-2026-101', customer: 'Selamawit Girma Kebede (VTX0018020)', product: 'Salary Loan', reqAmt: 50000, disbursed: 50000, stage: 'Active', status: 'Active' },
      { id: 'LN-2026-102', customer: 'Abebe Bikila Desta (VTX0018021)', product: 'SME Growth Loan', reqAmt: 120000, disbursed: 0, stage: 'Committee Review', status: 'Pending' },
      { id: 'LN-2026-103', customer: 'Tigist Alemu Tadesse (VTX0018022)', product: 'Housing Micro-Loan', reqAmt: 250000, disbursed: 0, stage: 'Committee Review', status: 'Pending' }
    ];
    const LOAN_COLLATERALS = [
      { ref: 'COL-1001', name: 'Compulsory Savings Lien', cat: 'Cash / Savings', est: 60000, used: 50000, ins: 'N/A', status: 'Verified' },
      { ref: 'COL-1002', name: 'Toyota Corolla Libre', cat: 'Vehicle / Libre', est: 850000, used: 120000, ins: 'Insured', status: 'Verified' },
      { ref: 'COL-1003', name: 'Bole Title Deed #4455', cat: 'Real Estate', est: 2400000, used: 250000, ins: 'Insured', status: 'Verified' }
    ];
    const LOAN_COL_CATS = [
      { code: '0011', name: 'HOUSE / Title Deed', ltv: '70%', status: 'Verified' },
      { code: '01', name: 'LIBRE (Vehicle)', ltv: '60%', status: 'Verified' },
      { code: '8900', name: 'Salary Guarantee', ltv: '100%', status: 'Verified' },
      { code: '6224', name: 'Cheque / Savings Lien', ltv: '90%', status: 'Verified' }
    ];
    const LOAN_CATS = [
      { code: '2425', name: 'HOUSE LOAN', avail: 'AVAILABLE', status: 'Verified' },
      { code: '1213', name: 'CAR LOAN', avail: 'AVAILABLE', status: 'Verified' },
      { code: '3621', name: 'SHORT TERM LOAN', avail: 'AVAILABLE', status: 'Verified' },
      { code: '105', name: 'EMERGENCY 105 DAYS', avail: 'AVAILABLE', status: 'Verified' }
    ];
    const LOAN_GROUPS = [
      { code: '00166', name: 'Addis Solidarity Group', max: 5, ref: '11221', uncol: 'Yes', status: 'Active' },
      { code: '002', name: 'Bole Women SME', max: 8, ref: '100789', uncol: 'No', status: 'Active' },
      { code: '004', name: 'Hawassa Traders', max: 4, ref: '321', uncol: 'Yes', status: 'Active' }
    ];
    const LOAN_PRODUCTS = [
      { code: '01', name: 'Salary Loan', cat: 'Individual', rate: '12%', curr: 'ETB', avail: 'AVAILABLE' },
      { code: '0021', name: '30 Days Emergency Loan', cat: 'Short Term', rate: '10%', curr: 'ETB', avail: 'AVAILABLE' },
      { code: 'CL-005', name: 'Vehicle & Equipment Loan', cat: 'Vehicle Loan', rate: '14%', curr: 'ETB', avail: 'AVAILABLE' },
      { code: '1324', name: 'Housing Micro-Loan', cat: 'House Loan', rate: '11%', curr: 'ETB', avail: 'AVAILABLE' }
    ];
    const LOAN_BATCHES = [
      { code: 'SA00', name: 'Calculate Interest', interval: 'DAILY', lastRun: 'Nov 28, 2026', status: 'ACTIVE' },
      { code: 'LC00', name: 'Loan Operation & Penalties', interval: 'DAILY', lastRun: 'Nov 28, 2026', status: 'ACTIVE' },
      { code: 'TRC01', name: 'PAR Classification', interval: 'MONTHLY', lastRun: 'Nov 01, 2026', status: 'STANDBY' }
    ];
    const LOAN_REQUESTS = [
      { id: 'REQ-401', customer: 'Ayalneh Addis (VTX0018025)', purpose: 'Working Capital', amt: 45000, status: 'Pending', source: 'Mobile App', step: 1 },
      { id: 'REQ-402', customer: 'Mekdes Tadesse (VTX0018026)', purpose: 'Emergency Medical', amt: 15000, status: 'Pending', source: 'Mobile App', step: 2 }
    ];

    function getLoanReqStepInfo(step) {
      const steps = {
        1: { label: '1. Scan & KYC Check', nextBtn: 'Verify Scan & KYC', cls: 'review' },
        2: { label: '2. Collateral Check', nextBtn: 'Verify Collateral', cls: 'review' },
        3: { label: '3. Committee Review', nextBtn: 'Approve Committee', cls: 'review' },
        4: { label: '4. Final Disbursement', nextBtn: 'Disburse Loan', cls: 'ok' },
        5: { label: 'Disbursed & Active', nextBtn: null, cls: 'ok' },
        '-1': { label: 'Rejected', nextBtn: null, cls: 'warn' }
      };
      return steps[step] || steps[1];
    }

    function advanceLoanReqStep(id) {
      const r = LOAN_REQUESTS.find(x => x.id === id);
      if (!r) return;
      if (r.step < 5) {
        r.step += 1;
        if (r.step === 5) r.status = 'Approved';
        const info = getLoanReqStepInfo(r.step);
        showToast(`${r.id} advanced to: ${info.label}`);
        renderLoanTables();
      }
    }

    function syncMobileLoanRequests() {
      try {
        const raw = localStorage.getItem('vertex_loan_requests');
        if (!raw) return;
        const incoming = JSON.parse(raw);
        if (!Array.isArray(incoming)) return;
        let added = 0;
        incoming.forEach(item => {
          if (item && item.id && !LOAN_REQUESTS.some(x => x.id === item.id)) {
            LOAN_REQUESTS.unshift({
              id: item.id,
              customer: item.customer || 'Mobile Member',
              purpose: item.purpose || 'Mobile Loan Request',
              amt: Number(item.amt || 0),
              status: 'Pending',
              source: item.source || 'Mobile App',
              step: 1
            });
            added++;
          }
        });
        if (added > 0) {
          renderLoanTables();
          showToast(`New Mobile Loan Request received (${added} pending scan & KYC)!`);
        }
      } catch (e) {}
    }
    window.addEventListener('storage', (e) => {
      if (e.key === 'vertex_loan_requests') syncMobileLoanRequests();
    });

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
      renderLoanBorrowerPerf();
    }

    function renderLoanBorrowerPerf() {
      const box = $('#loanBorrowerPerfBody');
      if (!box) return;
      const type = $('#perfEntityType')?.value || 'person';
      const sel = $('#perfEntitySelect');
      if (type === 'group') {
        if (sel && !sel.dataset.modeGroup) {
          sel.dataset.modeGroup = '1';
          sel.innerHTML = `
            <option value="GRP-BOLE-01">Bole SME Solidarity Group (12 Members)</option>
            <option value="GRP-KIRKOS-02">Kirkos Women's SACCO Group (18 Members)</option>`;
        }
        const gId = sel?.value || 'GRP-BOLE-01';
        const isBole = gId === 'GRP-BOLE-01';
        box.innerHTML = `<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;margin-top:8px">
          <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
            <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Group Credit Grade</div>
            <div style="font-size:18px;font-weight:800;color:#008744;font-family:'Space Grotesk';margin:4px 0">${isBole ? 'A+ (98% On-Time)' : 'A (95% On-Time)'}</div>
            <div style="font-size:11px;color:var(--mut)">${isBole ? '12 active members · 0 defaults' : '18 active members · 1 minor delay'}</div>
          </div>
          <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
            <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Group Total Savings</div>
            <div style="font-size:18px;font-weight:800;color:var(--pri);font-family:'Space Grotesk';margin:4px 0">ETB ${isBole ? '420,000' : '685,000'}</div>
            <div style="font-size:11px;color:var(--mut)">Max Group Limit: ETB ${isBole ? '1,260,000' : '2,055,000'}</div>
          </div>
          <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
            <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Active Group Loan</div>
            <div style="font-size:18px;font-weight:800;color:var(--ink);font-family:'Space Grotesk';margin:4px 0">ETB ${isBole ? '180,000' : '310,000'}</div>
            <div style="font-size:11px;color:var(--mut)">Joint &amp; Several Guarantee</div>
          </div>
          <div style="padding:12px;border-radius:10px;background:#ECFDF5;border:1px solid rgba(0,200,100,0.25)">
            <div style="font-size:10px;font-weight:700;color:#065F46;text-transform:uppercase">Lending Decision</div>
            <div style="font-size:15px;font-weight:800;color:#065F46;margin:4px 0">Recommended</div>
            <div style="font-size:11px;color:#047857">Eligible for next cycle</div>
          </div>
        </div>`;
        return;
      }

      if (sel && sel.dataset.modeGroup) {
        delete sel.dataset.modeGroup;
        sel.innerHTML = REG_CUSTOMERS.slice(0, 6).map(c => `<option value="${esc(c.id)}">${esc(c.name)} (${esc(c.id)})</option>`).join('');
      }
      const cId = sel?.value || 'VTX0018021';
      const c = REG_CUSTOMERS.find(x => x.id === cId) || REG_CUSTOMERS[0];
      const totalSav = c.totalBalance || c.bal || 0;
      const maxLoan = c.loanLimit || totalSav * 3;
      const activeBal = c.loanBalance || 0;
      const availLimit = Math.max(0, maxLoan - activeBal);
      const isVerified = c.status === 'verified';
      const score = isVerified ? (activeBal === 0 ? 'A+ (785/850)' : 'A (740/850)') : 'B- (640/850)';
      box.innerHTML = `<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;margin-top:8px">
        <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
          <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Credit Score &amp; KYC</div>
          <div style="font-size:17px;font-weight:800;color:${isVerified ? '#008744' : '#B45309'};font-family:'Space Grotesk';margin:4px 0">${score}</div>
          <div style="font-size:11px;color:var(--mut)">${esc(c.kyc || c.status)} &bull; ${esc(c.occupation || 'Member')}</div>
        </div>
        <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
          <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Total Savings &amp; Shares</div>
          <div style="font-size:17px;font-weight:800;color:var(--pri);font-family:'Space Grotesk';margin:4px 0">ETB ${totalSav.toLocaleString()}</div>
          <div style="font-size:11px;color:var(--mut)">3x Limit: ETB ${maxLoan.toLocaleString()}</div>
        </div>
        <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)">
          <div style="font-size:10px;font-weight:700;color:var(--mut);text-transform:uppercase">Active Loan &amp; Repayment</div>
          <div style="font-size:17px;font-weight:800;color:var(--ink);font-family:'Space Grotesk';margin:4px 0">ETB ${activeBal.toLocaleString()}</div>
          <div style="font-size:11px;color:var(--mut)">${activeBal === 0 ? '100% Clean · 0 Arrears' : 'On-time repayment · 0 PAR'}</div>
        </div>
        <div style="padding:12px;border-radius:10px;background:${isVerified ? '#ECFDF5' : '#FFFBEB'};border:1px solid ${isVerified ? 'rgba(0,200,100,0.25)' : 'rgba(245,158,11,0.3)'}">
          <div style="font-size:10px;font-weight:700;color:${isVerified ? '#065F46' : '#92400E'};text-transform:uppercase">Lending Decision</div>
          <div style="font-size:15px;font-weight:800;color:${isVerified ? '#065F46' : '#92400E'};margin:4px 0">${isVerified ? 'Eligible to Lend' : 'Pending KYC'}</div>
          <div style="font-size:11px;color:${isVerified ? '#047857' : '#B45309'}">Available: ETB ${availLimit.toLocaleString()}</div>
        </div>
      </div>`;
    }

    function submitLoanApp() {
      const mem = ($('#loanAppMem')?.value || '').trim() || 'VTX0018020';
      const prod = ($('#loanAppProd')?.value || 'Salary Loan').split(' (')[0];
      const amt = parseInt($('#loanAppAmt')?.value, 10) || 0;
      if (amt <= 0) { showModuleNotice('Enter a valid loan amount'); return; }
      const id = 'LN-2026-' + Math.floor(104 + Math.random() * 890);
      LOAN_FILES.unshift({ id, customer: mem, product: prod, reqAmt: amt, disbursed: 0, stage: 'Committee Review', status: 'Pending' });
      renderLoanTables();
      showModuleNotice(`Application ${id} submitted to Credit Committee`);
      openLoanTab('committee');
    }

    function decideLoanApp(id, approve) {
      const f = LOAN_FILES.find(x => x.id === id);
      if (!f) return;
      f.status = approve ? 'Active' : 'Rejected';
      f.stage = approve ? 'Disbursed' : 'Committee Rejected';
      if (approve) f.disbursed = f.reqAmt;
      renderLoanTables();
      showModuleNotice(`${id} ${approve ? 'Approved & Disbursed' : 'Rejected'}`);
    }

    function runLoanBatch(code) {
      const b = LOAN_BATCHES.find(x => x.code === code);
      if (b) { b.lastRun = 'Just now'; b.status = 'ACTIVE'; }
      renderLoanTables();
      showModuleNotice(`Batch job ${code} executed successfully`);
    }

    function approveLoanReq(id, approve) {
      const r = LOAN_REQUESTS.find(x => x.id === id);
      if (!r) return;
      r.status = approve ? 'Approved' : 'Rejected';
      if (approve) {
        LOAN_FILES.unshift({ id: 'LN-' + id, customer: r.customer, product: 'Standard Loan', reqAmt: r.amt, disbursed: 0, stage: 'Committee Review', status: 'Pending' });
      }
      renderLoanTables();
      showModuleNotice(`Request ${id} ${approve ? 'forwarded to Credit Committee' : 'Rejected'}`);
    }

    function renderLoanTables() {
      const pendingComm = LOAN_FILES.filter(x => x.status === 'Pending');
      const pendingReq = LOAN_REQUESTS.filter(x => x.status === 'Pending');
      if ($('#loanCommCount')) $('#loanCommCount').textContent = pendingComm.length;
      if ($('#loanReqCount')) $('#loanReqCount').textContent = pendingReq.length;
      if ($('#loanOvPending')) $('#loanOvPending').textContent = pendingComm.length;
      if ($('#loanOvActive')) $('#loanOvActive').textContent = 108 + LOAN_FILES.filter(x => x.status === 'Active').length;

      const q = ($('#loanFileSearch')?.value || '').trim().toLowerCase();
      const files = q ? LOAN_FILES.filter(f => f.id.toLowerCase().includes(q) || f.customer.toLowerCase().includes(q)) : LOAN_FILES;
      if ($('#loanFilesTbody')) {
        $('#loanFilesTbody').innerHTML = files.map(f => `<tr>
          <td><span class="cbs-code-chip">${esc(f.id)}</span></td><td><b>${esc(f.customer)}</b></td><td>${esc(f.product)}</td>
          <td><b>ETB ${f.reqAmt.toLocaleString()}</b></td><td>ETB ${f.disbursed.toLocaleString()}</td><td>${esc(f.stage)}</td>
          <td><span class="dash-status-pill ${f.status==='Active'?'ok':'review'}">${esc(f.status)}</span></td>
        </tr>`).join('');
      }
      if ($('#loanColTbody')) {
        $('#loanColTbody').innerHTML = LOAN_COLLATERALS.map(c => `<tr>
          <td><span class="cbs-code-chip">${esc(c.ref)}</span></td><td><b>${esc(c.name)}</b></td><td>${esc(c.cat)}</td>
          <td>ETB ${c.est.toLocaleString()}</td><td>ETB ${c.used.toLocaleString()}</td><td>${esc(c.ins)}</td>
          <td><span class="dash-status-pill ok">${esc(c.status)}</span></td>
        </tr>`).join('');
      }
      if ($('#loanColCatTbody')) {
        $('#loanColCatTbody').innerHTML = LOAN_COL_CATS.map(c => `<tr><td><span class="cbs-code-chip">${esc(c.code)}</span></td><td><b>${esc(c.name)}</b></td><td>${esc(c.ltv)}</td><td><span class="dash-status-pill ok">${esc(c.status)}</span></td></tr>`).join('');
      }
      if ($('#loanCatTbody')) {
        $('#loanCatTbody').innerHTML = LOAN_CATS.map(c => `<tr><td><span class="cbs-code-chip">${esc(c.code)}</span></td><td><b>${esc(c.name)}</b></td><td><span class="dash-status-pill ok">${esc(c.avail)}</span></td><td><span class="dash-status-pill ok">${esc(c.status)}</span></td></tr>`).join('');
      }
      if ($('#loanGroupsTbody')) {
        $('#loanGroupsTbody').innerHTML = LOAN_GROUPS.map(g => `<tr><td><span class="cbs-code-chip">${esc(g.code)}</span></td><td><b>${esc(g.name)}</b></td><td>${g.max}</td><td>${esc(g.ref)}</td><td>${esc(g.uncol)}</td><td><span class="dash-status-pill ok">${esc(g.status)}</span></td></tr>`).join('');
      }
      if ($('#loanProdTbody')) {
        $('#loanProdTbody').innerHTML = LOAN_PRODUCTS.map(p => `<tr><td><span class="cbs-code-chip">${esc(p.code)}</span></td><td><b>${esc(p.name)}</b></td><td>${esc(p.cat)}</td><td>${esc(p.rate)}</td><td>${esc(p.curr)}</td><td><span class="dash-status-pill ok">${esc(p.avail)}</span></td></tr>`).join('');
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
      if ($('#loanBatchTbody')) {
        $('#loanBatchTbody').innerHTML = LOAN_BATCHES.map(b => `<tr>
          <td><span class="cbs-code-chip">${esc(b.code)}</span></td><td><b>${esc(b.name)}</b></td><td>${esc(b.interval)}</td><td>${esc(b.lastRun)}</td>
          <td><span class="dash-status-pill ${b.status==='ACTIVE'?'ok':'review'}">${esc(b.status)}</span></td>
          <td style="text-align:right;display:flex;gap:6px;justify-content:flex-end">
            <button type="button" class="btn-table-action" title="View Detail" onclick="viewLoanBatchDetail('${esc(b.code)}')">${EYE_ICO}View</button>
            <button type="button" class="btn-table-action" onclick="runLoanBatch('${esc(b.code)}')">Run Now</button>
          </td>
        </tr>`).join('');
      }
      if ($('#loanReqTbody')) {
        $('#loanReqTbody').innerHTML = LOAN_REQUESTS.map(r => {
          const info = getLoanReqStepInfo(r.step || (r.status === 'Approved' ? 5 : 1));
          return `<tr>
          <td><span class="cbs-code-chip">${esc(r.id)}</span></td>
          <td><b>${esc(r.customer)}</b><div style="font-size:10.5px;color:var(--mut)">Source: ${esc(r.source || 'Mobile App')}</div></td>
          <td>${esc(r.purpose)}</td>
          <td><b>ETB ${r.amt.toLocaleString()}</b></td>
          <td><span class="dash-status-pill ${info.cls}">${esc(info.label)}</span></td>
          <td style="text-align:right;display:flex;gap:6px;justify-content:flex-end;flex-wrap:wrap">
            <button type="button" class="btn-table-action" title="View Detail" onclick="viewLoanReqDetail('${esc(r.id)}')">${EYE_ICO}View</button>
            ${info.nextBtn ? `<button type="button" class="btn-table-action" style="background:rgba(0,200,100,0.12);color:var(--pri);font-weight:700" onclick="advanceLoanReqStep('${esc(r.id)}')">${esc(info.nextBtn)}</button>` : ''}
            ${r.status==='Pending' ? `<button type="button" class="btn-table-action" style="color:#DC2626" onclick="approveLoanReq('${esc(r.id)}', false)">Reject</button>` : ''}
          </td>
        </tr>`;
        }).join('');
      }
    }
    const COA_CLASSES = [
      { cat: 'Asset', acc: '1000', curr: 'ETB - etb', side: 'D', status: 'VERIFIED' },
      { cat: 'Liability', acc: '2000', curr: 'ETB - etb', side: 'C', status: 'VERIFIED' },
      { cat: 'Capital', acc: '3000', curr: 'ETB - etb', side: 'C', status: 'VERIFIED' },
      { cat: 'Revenue', acc: '4000', curr: 'ETB - etb', side: 'C', status: 'VERIFIED' },
      { cat: 'Expense', acc: '5000', curr: 'ETB - etb', side: 'D', status: 'VERIFIED' },
      { cat: 'Contra Asset', acc: '6000', curr: 'ETB - etb', side: 'C', status: 'VERIFIED' }
    ];
    const COA_LEAVES = [
      { name: 'Cash on Hand', acc: '1010-01', curr: 'ETB', side: 'D', cf: 'Operating', office: 'Bole Main', status: 'VERIFIED' },
      { name: 'Vault Cash', acc: '1010-02', curr: 'ETB', side: 'D', cf: 'Operating', office: 'Bole Main', status: 'VERIFIED' },
      { name: 'Telebirr Settlement', acc: '1020-04', curr: 'ETB', side: 'D', cf: 'Operating', office: 'Head Office', status: 'VERIFIED' },
      { name: 'Compulsory Savings', acc: '2010-01', curr: 'ETB', side: 'C', cf: 'Financing', office: 'All Branches', status: 'VERIFIED' },
      { name: 'Share Capital', acc: '3010-01', curr: 'ETB', side: 'C', cf: 'Financing', office: 'All Branches', status: 'VERIFIED' },
      { name: 'Registration Fee Income', acc: '4010-01', curr: 'ETB', side: 'C', cf: 'Operating', office: 'All Branches', status: 'VERIFIED' }
    ];
    const COA_TREE = [
      { code: '1000', name: 'Assets', side: 'DR', color: '#154F4B', total: 'ETB 54,820,400', groups: [
        { code: '1010', name: 'Cash & Bank', leaves: [
          { code: '1010-01', name: 'Cash on Hand', bal: 'ETB 1,450,000' },
          { code: '1010-02', name: 'Vault Cash', bal: 'ETB 4,200,000' },
          { code: '1010-03', name: 'Teller Cash Account', bal: 'ETB 680,000' },
          { code: '1010-04', name: 'Petty Cash Fund', bal: 'ETB 50,000' },
          { code: '1010-05', name: 'CBE Settlement Account', bal: 'ETB 12,400,000' },
          { code: '1010-06', name: 'Awash Bank Current', bal: 'ETB 6,850,000' },
          { code: '1010-07', name: 'Telebirr Float Account', bal: 'ETB 3,920,000' }
        ]},
        { code: '1200', name: 'Member Loans', leaves: [
          { code: '1200-01', name: 'Salary Loan', bal: 'ETB 12,800,000' },
          { code: '1200-02', name: 'SME Growth Loan', bal: 'ETB 6,400,000' },
          { code: '1200-03', name: 'Housing Micro-Loan', bal: 'ETB 3,200,000' },
          { code: '1200-04', name: 'Vehicle Loan', bal: 'ETB 1,850,000' },
          { code: '1200-05', name: 'Emergency 105-Day Loan', bal: 'ETB 620,400' }
        ]},
        { code: '1300', name: 'Receivables & Fixed Assets', leaves: [
          { code: '1300-01', name: 'Accrued Interest Receivable', bal: 'ETB 240,000' },
          { code: '1300-02', name: 'Office Equipment & IT', bal: 'ETB 160,000' }
        ]}
      ]},
      { code: '2000', name: 'Liabilities', side: 'CR', color: '#008744', total: 'ETB 38,410,000', groups: [
        { code: '2010', name: 'Member Deposits', leaves: [
          { code: '2010-01', name: 'Compulsory Savings', bal: 'ETB 24,500,000' },
          { code: '2010-02', name: 'Voluntary Savings', bal: 'ETB 8,900,000' },
          { code: '2010-03', name: 'Kids / Youth Savings', bal: 'ETB 2,150,000' },
          { code: '2010-04', name: 'Time Deposit (Fixed)', bal: 'ETB 1,800,000' }
        ]},
        { code: '2100', name: 'Payables & Provisions', leaves: [
          { code: '2100-01', name: 'Interest Payable on Savings', bal: 'ETB 420,000' },
          { code: '2100-02', name: 'Loan Loss Provision (PAR)', bal: 'ETB 640,000' }
        ]}
      ]},
      { code: '3000', name: 'Capital & Reserves', side: 'CR', color: '#1D4ED8', total: 'ETB 11,250,000', groups: [
        { code: '3010', name: 'Member Equity', leaves: [
          { code: '3010-01', name: 'Paid-Up Share Capital', bal: 'ETB 8,400,000' },
          { code: '3010-02', name: 'Statutory Reserve (25%)', bal: 'ETB 1,850,000' },
          { code: '3010-03', name: 'Retained Earnings / Surplus', bal: 'ETB 1,000,000' }
        ]}
      ]},
      { code: '4000', name: 'Revenue / Income', side: 'CR', color: '#0F766E', total: 'ETB 6,840,000', groups: [
        { code: '4010', name: 'Operating Income', leaves: [
          { code: '4010-01', name: 'Loan Interest Income', bal: 'ETB 5,420,000' },
          { code: '4010-02', name: 'Registration & Passbook Fee', bal: 'ETB 680,000' },
          { code: '4010-03', name: 'Loan Processing Fee', bal: 'ETB 510,000' },
          { code: '4010-04', name: 'Late Payment Penalty Income', bal: 'ETB 230,000' }
        ]}
      ]},
      { code: '5000', name: 'Expenses', side: 'DR', color: '#B45309', total: 'ETB 2,980,000', groups: [
        { code: '5010', name: 'Operating Expenses', leaves: [
          { code: '5010-01', name: 'Interest Expense on Savings', bal: 'ETB 1,120,000' },
          { code: '5010-02', name: 'Staff Salaries & Benefits', bal: 'ETB 1,240,000' },
          { code: '5010-03', name: 'Branch Office Rent', bal: 'ETB 480,000' },
          { code: '5010-04', name: 'Utilities & Telecom', bal: 'ETB 140,000' }
        ]}
      ]}
    ];

    function toggleAllCoaTree(expand) {
      $$('#coaTreeHost details').forEach(d => { d.open = expand; });
    }
    const COA_IMPORTS = [
      { acc: '1010-01', name: 'Cash on Hand', side: 'Debit', bal: 450000 }
    ];

    function openCoaTab(tab, btn) {
  if (typeof renderCoa === 'function') renderCoa();
      const map = { classes: 'coaPaneClasses', leaves: 'coaPaneLeaves', hierarchical: 'coaPaneHierarchical', import: 'coaPaneImport' };
      Object.values(map).forEach(id => { const el = $('#' + id); if (el) el.hidden = true; });
      const target = $('#' + (map[tab] || 'coaPaneClasses'));
      if (target) target.hidden = false;
      $$('#coaSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.coaTab === tab));
      renderCoaTables();
    }

    function addCoaImportRow() {
      const acc = $('#coaImpAcc')?.value || '1010-01';
      const name = ($('#coaImpName')?.value || '').trim() || 'GL Account';
      const side = $('#coaImpSide')?.value || 'Debit';
      const bal = parseFloat($('#coaImpBal')?.value) || 0;
      COA_IMPORTS.push({ acc, name, side, bal });
      renderCoaTables();
      showModuleNotice(`Added ${acc} (${side})`);
    }

    function postCoaBalances() {
      if (!COA_IMPORTS.length) { showModuleNotice('No rows to post'); return; }
      showModuleNotice(`Posted ${COA_IMPORTS.length} GL opening balance(s)`);
    }

    function renderCoaTables() {
      const cq = ($('#coaClassSearch')?.value || '').trim().toLowerCase();
      const cls = cq ? COA_CLASSES.filter(c => c.cat.toLowerCase().includes(cq) || c.acc.includes(cq)) : COA_CLASSES;
      if ($('#coaClassesTbody')) {
        $('#coaClassesTbody').innerHTML = cls.map(c => `<tr><td><b>${esc(c.cat)}</b></td><td><span class="cbs-code-chip">${esc(c.acc)}</span></td><td>${esc(c.curr)}</td><td><b>${esc(c.side)}</b></td><td><span class="dash-status-pill ok">${esc(c.status)}</span></td></tr>`).join('');
      }
      const lq = ($('#coaLeafSearch')?.value || '').trim().toLowerCase();
      const lvs = lq ? COA_LEAVES.filter(l => l.name.toLowerCase().includes(lq) || l.acc.includes(lq)) : COA_LEAVES;
      if ($('#coaLeavesTbody')) {
        $('#coaLeavesTbody').innerHTML = lvs.map(l => `<tr><td><b>${esc(l.name)}</b></td><td><span class="cbs-code-chip">${esc(l.acc)}</span></td><td>${esc(l.curr)}</td><td><b>${esc(l.side)}</b></td><td>${esc(l.cf)}</td><td>${esc(l.office)}</td><td><span class="dash-status-pill ok">${esc(l.status)}</span></td></tr>`).join('');
      }
      if ($('#coaTreeHost')) {
        const tq = ($('#coaTreeSearch')?.value || '').trim().toLowerCase();
        $('#coaTreeHost').innerHTML = COA_TREE.map(cls => {
          const groupsHtml = cls.groups.map(g => {
            const leaves = tq ? g.leaves.filter(l => l.name.toLowerCase().includes(tq) || l.code.toLowerCase().includes(tq)) : g.leaves;
            if (tq && !leaves.length && !g.name.toLowerCase().includes(tq)) return '';
            return `<div style="margin-top:8px;padding-left:14px;border-left:2px solid rgba(21,79,75,0.12)">
              <div style="display:flex;align-items:center;gap:8px;padding:4px 0;font-size:12.5px;font-weight:700;color:var(--ink)">
                <span class="cbs-code-chip" style="font-size:10.5px">${esc(g.code)}</span>
                <span>${esc(g.name)}</span>
                <span style="font-size:10.5px;font-weight:500;color:var(--mut)">(${leaves.length})</span>
              </div>
              <div style="display:flex;flex-direction:column;gap:3px;margin-top:4px">
                ${leaves.map(l => `<div style="display:flex;align-items:center;justify-content:space-between;padding:7px 12px;background:#F8FAFA;border-radius:8px;border:1px solid rgba(21,79,75,0.06);font-size:12.5px">
                  <div style="display:flex;align-items:center;gap:10px"><span class="cbs-code-chip" style="font-size:10.5px;background:#fff">${esc(l.code)}</span><span style="font-weight:600;color:var(--ink)">${esc(l.name)}</span></div>
                  <span style="font-family:'Space Grotesk';font-weight:700;color:var(--pri);font-size:12.5px">${esc(l.bal)}</span>
                </div>`).join('')}
              </div>
            </div>`;
          }).join('');
          if (tq && !groupsHtml.trim()) return '';
          return `<details open style="border:1px solid rgba(21,79,75,0.12);border-left:4px solid ${cls.color};border-radius:12px;padding:12px 16px;background:#fff">
            <summary style="display:flex;align-items:center;justify-content:space-between;cursor:pointer;list-style:none;font-size:14px;font-weight:800;color:var(--ink)">
              <div style="display:flex;align-items:center;gap:10px">
                <span class="cbs-code-chip">${esc(cls.code)}</span>
                <span>${esc(cls.name)}</span>
                <span class="dash-status-pill ${cls.side==='DR'?'ok':'review'}" style="font-size:10px">${cls.side}</span>
              </div>
              <span style="font-family:'Space Grotesk';font-size:14px;font-weight:800;color:${cls.color}">${esc(cls.total)}</span>
            </summary>
            ${groupsHtml}
          </details>`;
        }).join('') || `<div style="text-align:center;padding:24px;color:var(--mut)">No matching GL accounts found.</div>`;
      }
      if ($('#coaImportTbody')) {
        $('#coaImportTbody').innerHTML = COA_IMPORTS.map((r, i) => `<tr><td><span class="cbs-code-chip">${esc(r.acc)}</span></td><td><b>${esc(r.name)}</b></td><td>${esc(r.side)}</td><td><b>ETB ${r.bal.toLocaleString()}</b></td><td style="text-align:right"><button type="button" class="btn-table-action" style="color:#DC2626" onclick="COA_IMPORTS.splice(${i},1);renderCoaTables()">Remove</button></td></tr>`).join('') || `<tr><td colspan="5" style="text-align:center;padding:16px;color:var(--mut)">No rows staged.</td></tr>`;
      }
    }
    renderCoaTables();
    const PROD_SAVING = [
      { name: 'Mandatory Savings', code: '1024', short: 'MAN.SAV', type: 'SAVING', curr: 'ETB', tr: 'No', wd: 'No', status: 'VERIFIED' },
      { name: 'Voluntary Savings', code: '3000', short: 'VOL.SAV', type: 'SAVING', curr: 'ETB', tr: 'Yes', wd: 'Yes', status: 'VERIFIED' },
      { name: 'Kids / Youth Savings', code: '2152', short: 'KIDS', type: 'SAVING', curr: 'ETB', tr: 'No', wd: 'Yes', status: 'VERIFIED' },
      { name: 'Time Deposit (Fixed)', code: '012', short: 'TDT', type: 'SAVING', curr: 'ETB', tr: 'No', wd: 'No', status: 'VERIFIED' },
      { name: 'Special Housing Savings', code: '4000', short: 'HSAV', type: 'SAVING', curr: 'ETB', tr: 'Yes', wd: 'No', status: 'VERIFIED' }
    ];
    const PROD_SHARE = [
      { name: 'Customer Share', curr: 'ETB', total: '103,000', price: '1,000', min: '10', max: '10,000', status: 'VERIFIED' },
      { name: 'Founder Share', curr: 'ETB', total: '1,000,000', price: '100', min: '1', max: '100', status: 'VERIFIED' },
      { name: 'Member Share', curr: 'ETB', total: '100,000', price: '1,000', min: '10', max: '1,000', status: 'VERIFIED' },
      { name: 'Education Share', curr: 'ETB', total: '6,000', price: '100', min: '2', max: '100', status: 'VERIFIED' }
    ];
    const PROD_TYPES = [
      { name: 'SAVING', code: '0606', desc: 'Compulsory & Voluntary Member Savings', status: 'VERIFIED' },
      { name: 'LOAN', code: '0009', desc: 'Individual & Group Credit Products', status: 'VERIFIED' },
      { name: 'SHARE', code: '0003', desc: 'Member Paid-Up Equity Shares', status: 'VERIFIED' },
      { name: 'TIME DEPOSIT', code: 'FTS01', desc: 'Fixed-Term High-Yield Deposit', status: 'VERIFIED' }
    ];
    const PROD_CHARGES = [
      { name: 'Registration Fee', applies: 'One-Time Fee', type: 'Flat', amt: 'ETB 500', pen: 'No', status: 'VERIFIED' },
      { name: 'Loan Service Fee', applies: 'Loan Disbursement', type: 'Percentage', amt: '2%', pen: 'No', status: 'VERIFIED' },
      { name: 'Loan Insurance Fee', applies: 'Loan Disbursement', type: 'Percentage', amt: '1.5%', pen: 'No', status: 'VERIFIED' },
      { name: 'Withdrawal Fee', applies: 'Withdrawal Fee', type: 'Percentage', amt: '1%', pen: 'No', status: 'VERIFIED' },
      { name: 'Late Payment Penalty', applies: 'Monthly Overdue', type: 'Percentage', amt: '5%', pen: 'Yes', status: 'VERIFIED' }
    ];

    function openProdTab(tab, btn) {
      const map = { saving: 'prodPaneSaving', share: 'prodPaneShare', types: 'prodPaneTypes', charges: 'prodPaneCharges' };
      Object.values(map).forEach(id => { const el = $('#' + id); if (el) el.hidden = true; });
      const target = $('#' + (map[tab] || 'prodPaneSaving'));
      if (target) target.hidden = false;
      $$('#prodSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.prodTab === tab));
      renderProdTables();
    }

    function renderProdTables() {
      const sq = ($('#prodSavSearch')?.value || '').trim().toLowerCase();
      const savs = sq ? PROD_SAVING.filter(x => x.name.toLowerCase().includes(sq) || x.code.includes(sq)) : PROD_SAVING;
      if ($('#prodSavTbody')) {
        $('#prodSavTbody').innerHTML = savs.map(x => `<tr><td><b>${esc(x.name)}</b></td><td><span class="cbs-code-chip">${esc(x.code)}</span></td><td>${esc(x.short)}</td><td>${esc(x.type)}</td><td>${esc(x.curr)}</td><td>${esc(x.tr)}</td><td>${esc(x.wd)}</td><td><span class="dash-status-pill ok">${esc(x.status)}</span></td></tr>`).join('');
      }
      const shq = ($('#prodShareSearch')?.value || '').trim().toLowerCase();
      const shs = shq ? PROD_SHARE.filter(x => x.name.toLowerCase().includes(shq)) : PROD_SHARE;
      if ($('#prodShareTbody')) {
        $('#prodShareTbody').innerHTML = shs.map(x => `<tr><td><b>${esc(x.name)}</b></td><td>${esc(x.curr)}</td><td>${esc(x.total)}</td><td><b>${esc(x.price)}</b></td><td>${esc(x.min)}</td><td>${esc(x.max)}</td><td><span class="dash-status-pill ok">${esc(x.status)}</span></td></tr>`).join('');
      }
      const tq = ($('#prodTypeSearch')?.value || '').trim().toLowerCase();
      const tps = tq ? PROD_TYPES.filter(x => x.name.toLowerCase().includes(tq) || x.desc.toLowerCase().includes(tq)) : PROD_TYPES;
      if ($('#prodTypeTbody')) {
        $('#prodTypeTbody').innerHTML = tps.map(x => `<tr><td><b>${esc(x.name)}</b></td><td><span class="cbs-code-chip">${esc(x.code)}</span></td><td>${esc(x.desc)}</td><td><span class="dash-status-pill ok">${esc(x.status)}</span></td></tr>`).join('');
      }
      const cq = ($('#prodChargeSearch')?.value || '').trim().toLowerCase();
      const chs = cq ? PROD_CHARGES.filter(x => x.name.toLowerCase().includes(cq) || x.applies.toLowerCase().includes(cq)) : PROD_CHARGES;
      if ($('#prodChargeTbody')) {
        $('#prodChargeTbody').innerHTML = chs.map(x => `<tr><td><b>${esc(x.name)}</b></td><td>${esc(x.applies)}</td><td>${esc(x.type)}</td><td><b>${esc(x.amt)}</b></td><td><span class="dash-status-pill ${x.pen==='Yes'?'review':'ok'}">${esc(x.pen)}</span></td><td><span class="dash-status-pill ok">${esc(x.status)}</span></td></tr>`).join('');
      }
    }
    renderProdTables();
    const EYE_ICO = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:-2px;margin-right:3px"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>`;

    function findMemberForDetail(str) {
      const s = (str || '').toLowerCase();
      const list = (typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS : []);
      return list.find(m => (m.id && s.includes(m.id.toLowerCase())) || (m.memberNumber && s.includes(m.memberNumber.toLowerCase())) || (m.name && s.includes(m.name.toLowerCase()))) || list[0] || null;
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
          : `<svg width="140" height="32" viewBox="0 0 180 42" fill="none"><path d="M8 31C16 10 24 5 28 22C31 35 39 10 47 19C53 26 59 14 68 20C74 24 80 16 89 21C98 26 108 13 120 20C130 26 144 17 168 19" stroke="#0C3433" stroke-width="2.4" stroke-linecap="round"/><path d="M22 36C54 32 104 31 162 32" stroke="#154F4B" stroke-width="1.1" opacity="0.45"/></svg>`)
          : `<span style="font-size:11px;color:#B45309;font-weight:700">Missing Signature</span>`;
        const accList = (cust.accounts || []).map(a => `<span class="cbs-code-chip" style="font-size:10.5px">${esc(a.type)}: ETB ${a.balance.toLocaleString()}</span>`).join(' ');
        custHtml = `
          <div style="padding:14px;border-radius:14px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.12)">
            <div style="display:flex;align-items:center;gap:14px;margin-bottom:12px">
              <img src="${cust.photo || ''}" alt="${esc(cust.name)}" style="width:68px;height:68px;border-radius:14px;object-fit:cover;border:2.5px solid #00C864;flex-shrink:0" onerror="this.style.display='none';this.nextElementSibling.style.display='flex'">
              <div style="display:none;width:68px;height:68px;border-radius:14px;background:#154F4B;color:#fff;font-weight:800;font-size:22px;align-items:center;justify-content:center;flex-shrink:0">${initials}</div>
              <div style="flex:1;min-width:0">
                <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
                  <div style="font-size:15.5px;font-weight:800;color:var(--ink)">${esc(cust.name)}</div>
                  <span class="dash-status-pill ok">${esc(cust.kyc || 'Verified')}</span>
                </div>
                <div style="font-size:11.5px;color:var(--mut);margin-top:2px">${esc(cust.memberNumber || cust.id)} &bull; ${esc(cust.phone || '')} &bull; ${esc(cust.idType || 'Fayda NID')}</div>
                <div style="font-size:11px;color:var(--mut);margin-top:2px">${esc(cust.occupation || '')} &bull; ${esc(cust.address || '')}</div>
              </div>
            </div>
            <div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:8px;margin-bottom:10px">
              <div style="padding:8px 10px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.08)"><div style="font-size:9.5px;color:var(--mut);font-weight:700;text-transform:uppercase">Total Balance</div><div style="font-size:13px;font-weight:800;color:var(--pri);font-family:'Space Grotesk'">ETB ${(cust.totalBalance || cust.bal || 0).toLocaleString()}</div></div>
              <div style="padding:8px 10px;background:#fff;border-radius:9px;border:1px solid rgba(21,79,75,0.08)"><div style="font-size:9.5px;color:var(--mut);font-weight:700;text-transform:uppercase">Loan Limit</div><div style="font-size:13px;font-weight:800;color:var(--ink);font-family:'Space Grotesk'">ETB ${(cust.loanLimit || 0).toLocaleString()}</div></div>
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
        : `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="completePendingTrxn('${esc(t.ref)}');$('#cbsDetailModal').hidden=true">Complete</button>`;
      openDetailModal('PAYMENT TRANSACTION', t.ref, [
        ['Transaction Type', t.type], ['Status', t.status],
        ['Member / Account', t.member], ['Channel', t.ch || 'Internal CBS'],
        ['Amount', 'ETB ' + (t.amt || 0).toLocaleString()], ['Branch Desk', 'Bole Main · Desk #02']
      ], acts, t.member);
    }

    function viewLoanCommDetail(id) {
      const f = LOAN_FILES.find(x => x.id === id);
      if (!f) return;
      const acts = `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="decideLoanApp('${esc(f.id)}',true);$('#cbsDetailModal').hidden=true">Approve &amp; Disburse</button><button type="button" class="btn s" style="color:#DC2626;padding:8px 14px;font-size:12.5px" onclick="decideLoanApp('${esc(f.id)}',false);$('#cbsDetailModal').hidden=true">Reject</button>`;
      openDetailModal('CREDIT COMMITTEE', f.id, [
        ['Customer', f.customer], ['Product', f.product],
        ['Requested Amount', 'ETB ' + f.reqAmt.toLocaleString()], ['Disbursed', 'ETB ' + f.disbursed.toLocaleString()],
        ['Stage', f.stage], ['Status', f.status]
      ], acts, f.customer);
    }

    function viewLoanReqDetail(id) {
      const r = LOAN_REQUESTS.find(x => x.id === id);
      if (!r) return;
      const acts = r.status === 'Pending'
        ? `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="approveLoanReq('${esc(r.id)}',true);$('#cbsDetailModal').hidden=true">Approve</button><button type="button" class="btn s" style="color:#DC2626;padding:8px 14px;font-size:12.5px" onclick="approveLoanReq('${esc(r.id)}',false);$('#cbsDetailModal').hidden=true">Reject</button>`
        : '';
      openDetailModal('CUSTOMER LOAN REQUEST', r.id, [
        ['Customer', r.customer], ['Purpose', r.purpose],
        ['Requested Amount', 'ETB ' + r.amt.toLocaleString()], ['Status', r.status]
      ], acts, r.customer);
    }

    function viewLoanBatchDetail(code) {
      const b = LOAN_BATCHES.find(x => x.code === code);
      if (!b) return;
      const acts = `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="runLoanBatch('${esc(b.code)}');$('#cbsDetailModal').hidden=true">Run Now</button>`;
      openDetailModal('LOAN BATCH JOB', b.name, [
        ['Job Code', b.code], ['Interval', b.interval],
        ['Last Run', b.lastRun], ['Status', b.status]
      ], acts);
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

function toggleStaffAi(force) {
  const p = document.getElementById('staffAiPanel');
  if (!p) return;
  p.classList.toggle('open', typeof force === 'boolean' ? force : !p.classList.contains('open'));
  if (p.classList.contains('open')) {
    setTimeout(() => document.getElementById('staffAiInput')?.focus(), 80);
  }
}
function appendStaffAiMsg(text, who) {
  const box = document.getElementById('staffAiMsgs');
  if (!box) return;
  const d = document.createElement('div');
  d.className = 'sai-msg ' + who;
  d.innerHTML = text;
  box.appendChild(d);
  box.scrollTop = box.scrollHeight;
}
function askStaffAi(q) {
  const inp = document.getElementById('staffAiInput');
  if (inp) inp.value = q;
  sendStaffAi();
}
function sendStaffAi() {
  const inp = document.getElementById('staffAiInput');
  const q = (inp?.value || '').trim();
  if (!q) return;
  inp.value = '';
  appendStaffAiMsg(q.replace(/</g, '&lt;'), 'usr');
  const ql = q.toLowerCase();
  let reply = '';

  const custs = typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS : [];
  const found = custs.find(c => ql.includes((c.id || '').toLowerCase()) || ql.includes((c.name || '').toLowerCase().split(' ')[0]));
  if (found) {
    reply = `<b>${found.name}</b> (${found.id})<br>Total Balance: <b>ETB ${(found.totalBalance || 0).toLocaleString()}</b> &bull; Loan Limit: <b>ETB ${(found.loanLimit || 0).toLocaleString()}</b><br>Status: ${found.kyc} &bull; ${found.phone}`;
  } else if (ql.includes('auth') || ql.includes('pending')) {
    const trx = typeof PAY_TRXNS !== 'undefined' ? PAY_TRXNS.filter(t => t.status === 'Needs Auth' || t.status === 'Pending') : [];
    reply = `There are <b>${trx.length}</b> transactions awaiting authorization/completion. Open <b>Payments &rarr; Authorize Trxns</b> to review and approve.`;
  } else if (ql.includes('loan') || ql.includes('committee')) {
    const lf = typeof LOAN_FILES !== 'undefined' ? LOAN_FILES.filter(f => f.status === 'Pending') : [];
    const lr = typeof LOAN_REQUESTS !== 'undefined' ? LOAN_REQUESTS.filter(r => r.status === 'Pending') : [];
    reply = `<b>${lf.length}</b> loan files in Credit Committee review and <b>${lr.length}</b> customer loan requests pending.`;
  } else if (ql.includes('cash') || ql.includes('summary') || ql.includes('vault')) {
    reply = `Bole Main Desk #02 vault is balanced at <b>ETB 60,000</b>. Today's clearing: Telebirr 54%, CBE Birr 21%, CBE Bank 12%. Check <b>Finance &rarr; Cash Position</b> for live till &amp; vault balances.`;
  } else if (ql.includes('audit') || ql.includes('discrepan') || ql.includes('ticket')) {
    reply = `<b>Auditing &amp; Ticket Reconciliation</b> tracks Branch &amp; Head Office transactions against physical tickets across <b>Overview</b>, <b>Audited</b>, <b>Discrepant</b>, and <b>Unaudited</b> tabs.`;
  } else if (ql.includes('report') || ql.includes('nbe') || ql.includes('aml') || ql.includes('par')) {
    reply = `<b>Reports</b> includes 13 Core Banking modules: Financial Statements, Credit &amp; PAR, HQ Consolidated, NBE Statutory Filings, AML Risk Intelligence, Mobile Banking, Transaction, Member, Account, Share, and Onboarding summaries. Use <b>Print / PDF</b> for clean printouts.`;
  } else if (ql.includes('finance') || ql.includes('trial') || ql.includes('dividend') || ql.includes('asset') || ql.includes('closing')) {
    reply = `<b>Finance &amp; Settlement</b> covers Trial Balance, Daily Trial Balance, Posting Journal, Cash Position, GL Reports, Share Dividends, Fixed Asset Management, Income Statement, P&amp;L, and EOD/EOM/EOY Closing.`;
  } else if (ql.includes('reg') || ql.includes('kyc') || ql.includes('fayda') || ql.includes('onboard')) {
    reply = `<b>Registration</b> supports Telebirr, CBE Birr, and Branch Desk onboarding with Fayda NID biometric verification, share capital intake, and instant member ID generation (e.g. VTX0018021).`;
  } else if (ql.includes('admin') || ql.includes('batch') || ql.includes('setting') || ql.includes('role') || ql.includes('help')) {
    reply = `<b>Settings &amp; Config</b> manages Chart of Accounts (COA), SACCO Products, and <b>Batch Jobs</b> (EOD-INT, LN-PEN, SO-SWEEP). <b>Admin</b> manages RBAC roles and Maker-Checker dual-control limits (ETB 50,000+).`;
  } else {
    reply = `I'm <b>Vertex CBS Copilot</b>. Ask me about:<br>&bull; <b>Member lookup</b> (e.g. <code>VTX0018021</code> or <code>Abebe</code>)<br>&bull; <b>Pending authorizations</b> &amp; <b>Loan committee queue</b><br>&bull; <b>Finance</b> (Trial Balance, Dividends, Assets, Closing)<br>&bull; <b>Auditing</b>, <b>NBE/AML Reports</b>, <b>Batch Jobs</b>, or <b>Registration</b>.`;
  }
  setTimeout(() => appendStaffAiMsg(reply, 'bot'), 180);
}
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
const AUDIT_LOGS = [
  { ts: '2026-12-02 16:42:11', actor: 'Selamawit T. (Teller #02) -> Dawit B. (Mgr)', mod: 'Transaction', action: 'High-Value Cash Deposit (ETB 120,000)', target: 'VTX0018021', ip: '10.20.4.18 · Desk #02', status: 'VERIFIED' },
  { ts: '2026-12-02 16:15:04', actor: 'Tigist A. (Loan Officer)', mod: 'Loan', action: 'Collateral Valuation Verified (COL-1003)', target: 'LN-2026-102', ip: '10.20.4.22 · Loan Desk', status: 'VERIFIED' },
  { ts: '2026-12-02 15:50:39', actor: 'System Batch (EOD-INT)', mod: 'Transaction', action: 'Daily Savings Interest Accrual (1,420 accts)', target: 'GL 2010-01', ip: 'CBS-CORE-01', status: 'VERIFIED' },
  { ts: '2026-12-02 14:28:19', actor: 'Dawit B. (Branch Mgr)', mod: 'Admin', action: 'Updated Dual-Control Limit to ETB 50,000', target: 'RBAC Policy', ip: '10.20.4.10 · Mgr Desk', status: 'VERIFIED' },
  { ts: '2026-12-02 13:12:55', actor: 'Abebe K. (Teller #01)', mod: 'KYC', action: 'Fayda NID Biometric Verification', target: 'VTX0018020', ip: '10.20.4.14 · Desk #01', status: 'VERIFIED' }
];

function renderAuditTable() {
  const tbody = $('#auditLogTbody');
  if (!tbody) return;
  const mod = $('#auditModFilter')?.value || 'all';
  const q = ($('#auditSearch')?.value || '').trim().toLowerCase();
  const rows = AUDIT_LOGS.filter(r =>
    (mod === 'all' || r.mod === mod) &&
    (!q || r.actor.toLowerCase().includes(q) || r.action.toLowerCase().includes(q) || r.target.toLowerCase().includes(q))
  );
  tbody.innerHTML = rows.map(r => `<tr>
    <td style="font-size:11.5px;color:var(--mut)">${esc(r.ts)}</td>
    <td><b>${esc(r.actor)}</b></td>
    <td><span class="cbs-code-chip">${esc(r.mod)}</span></td>
    <td>${esc(r.action)}</td>
    <td><b>${esc(r.target)}</b></td>
    <td style="font-size:11.5px;color:var(--mut)">${esc(r.ip)}</td>
    <td><span class="dash-status-pill ok">${esc(r.status)}</span></td>
  </tr>`).join('') || `<tr><td colspan="7" style="text-align:center;color:var(--mut);padding:18px">No audit events match your filter.</td></tr>`;
}

function previewCbsReport(type) {
  const titleEl = $('#cbsReportTitle'), subEl = $('#cbsReportSub'), bodyEl = $('#cbsReportBody');
  if (!bodyEl) return;
  const reports = {
    trial: {
      title: 'Trial Balance & GL Summary',
      sub: 'As of Dec 02, 2026 · Currency: ETB · Balanced',
      html: `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>GL Code</th><th>Account Name</th><th>Category</th><th style="text-align:right">Debit (ETB)</th><th style="text-align:right">Credit (ETB)</th></tr></thead><tbody>
        <tr><td><span class="cbs-code-chip">1010-01</span></td><td><b>Cash on Hand &amp; Vault</b></td><td>Asset</td><td style="text-align:right">12,450,000.00</td><td style="text-align:right">0.00</td></tr>
        <tr><td><span class="cbs-code-chip">1200-01</span></td><td><b>Member Loan Portfolio</b></td><td>Asset</td><td style="text-align:right">38,920,000.00</td><td style="text-align:right">0.00</td></tr>
        <tr><td><span class="cbs-code-chip">2010-01</span></td><td><b>Compulsory &amp; Voluntary Savings</b></td><td>Liability</td><td style="text-align:right">0.00</td><td style="text-align:right">44,741,254.13</td></tr>
        <tr><td><span class="cbs-code-chip">3010-01</span></td><td><b>Paid-Up Share Capital</b></td><td>Capital</td><td style="text-align:right">0.00</td><td style="text-align:right">6,628,745.87</td></tr>
        <tr style="background:#F1F8F6;font-weight:800"><td colspan="3">TOTAL TRIAL BALANCE</td><td style="text-align:right">51,370,000.00</td><td style="text-align:right">51,370,000.00</td></tr>
      </tbody></table></div>`
    },
    par: {
      title: 'Loan Portfolio & PAR Aging Report',
      sub: 'Portfolio at Risk (NBE & SACCO Standard) · 109 Active Files',
      html: `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>Aging Bucket</th><th>Files</th><th style="text-align:right">Principal Outstanding (ETB)</th><th style="text-align:right">% of Portfolio</th><th>Provisioning</th></tr></thead><tbody>
        <tr><td><b>Current (0 Days)</b></td><td>101</td><td style="text-align:right">36,420,000.00</td><td style="text-align:right">93.6%</td><td><span class="dash-status-pill ok">1% General</span></td></tr>
        <tr><td><b>1 - 30 Days Past Due</b></td><td>5</td><td style="text-align:right">905,000.00</td><td style="text-align:right">2.3%</td><td><span class="dash-status-pill review">5% Watch</span></td></tr>
        <tr><td><b>31 - 90 Days (PAR &gt; 30)</b></td><td>2</td><td style="text-align:right">1,120,000.00</td><td style="text-align:right">2.9%</td><td><span class="dash-status-pill warn">25% Substandard</span></td></tr>
        <tr><td><b>90+ Days Past Due</b></td><td>1</td><td style="text-align:right">475,000.00</td><td style="text-align:right">1.2%</td><td><span class="dash-status-pill warn">50% Doubtful</span></td></tr>
      </tbody></table></div>`
    },
    teller: {
      title: 'Daily Teller & Vault Cash Sheet',
      sub: 'Branch: Bole Main · Desk #02 · Dec 02, 2026',
      html: `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>Line Item</th><th>Count</th><th style="text-align:right">Amount (ETB)</th></tr></thead><tbody>
        <tr><td>Opening Vault &amp; Till Cash</td><td>—</td><td style="text-align:right">1,250,000.00</td></tr>
        <tr><td>(+) Cash Deposits Received</td><td>34</td><td style="text-align:right">645,500.00</td></tr>
        <tr><td>(-) Cash Withdrawals Paid</td><td>19</td><td style="text-align:right">312,000.00</td></tr>
        <tr style="background:#F1F8F6;font-weight:800"><td>Closing Physical Cash Balance</td><td>53</td><td style="text-align:right">1,583,500.00</td></tr>
      </tbody></table></div>`
    },
    shares: {
      title: 'Share Capital & Dividend Register',
      sub: 'Par Value: ETB 1,000 / Share · FY 2026',
      html: `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>Member ID</th><th>Member Name</th><th>Shares Held</th><th style="text-align:right">Paid-Up Capital (ETB)</th><th style="text-align:right">Est. Dividend (12%)</th></tr></thead><tbody>
        <tr><td><span class="cbs-code-chip">VTX0018021</span></td><td><b>Abebe Bikila Desta</b></td><td>4</td><td style="text-align:right">4,000.00</td><td style="text-align:right">480.00</td></tr>
        <tr><td><span class="cbs-code-chip">VTX0018020</span></td><td><b>Selamawit Girma Kebede</b></td><td>4</td><td style="text-align:right">4,000.00</td><td style="text-align:right">480.00</td></tr>
        <tr><td><span class="cbs-code-chip">VTX0018018</span></td><td><b>Hanna Tadesse Alemu</b></td><td>6</td><td style="text-align:right">6,000.00</td><td style="text-align:right">720.00</td></tr>
      </tbody></table></div>`
    }
  };
  const r = reports[type] || reports.trial;
  if (titleEl) titleEl.textContent = r.title;
  if (subEl) subEl.textContent = r.sub;
  bodyEl.innerHTML = r.html;
}

const ADMIN_STAFF = [
  { id: 'STF-101', name: 'Dawit Bekele', role: 'Branch Manager (Checker)', branch: 'Bole Main', limit: 'ETB 500,000', status: 'ACTIVE' },
  { id: 'STF-102', name: 'Selamawit Tesfaye', role: 'Senior Teller (Maker)', branch: 'Bole Main · Desk #02', limit: 'ETB 50,000', status: 'ACTIVE' },
  { id: 'STF-103', name: 'Tigist Alemu', role: 'Loan Officer', branch: 'Bole Main · Credit', limit: 'ETB 150,000', status: 'ACTIVE' },
  { id: 'STF-104', name: 'Yonas Kebede', role: 'Internal Auditor', branch: 'Head Office', limit: 'Read-Only', status: 'ACTIVE' }
];

function renderAdminStaff() {
  const tbody = $('#adminStaffTbody');
  if (!tbody) return;
  tbody.innerHTML = ADMIN_STAFF.map((s, idx) => `<tr>
    <td><span class="cbs-code-chip">${esc(s.id)}</span></td>
    <td><b>${esc(s.name)}</b></td>
    <td>${esc(s.role)}</td>
    <td>${esc(s.branch)}</td>
    <td><b>${esc(s.limit)}</b></td>
    <td><span class="dash-status-pill ${s.status === 'ACTIVE' ? 'ok' : 'warn'}">${esc(s.status)}</span></td>
    <td style="text-align:right"><button type="button" class="btn-table-action" onclick="ADMIN_STAFF[${idx}].status=ADMIN_STAFF[${idx}].status==='ACTIVE'?'LOCKED':'ACTIVE';renderAdminStaff();showToast('Staff status updated')">${s.status === 'ACTIVE' ? 'Lock' : 'Activate'}</button></td>
  </tr>`).join('');
}

function runGlobalCbsSearch() {
  const tbody = $('#globalSearchTbody');
  const countEl = $('#globalSearchCount');
  if (!tbody) return;
  const scope = $('#globalSearchScope')?.value || 'all';
  const q = ($('#globalSearchInput')?.value || '').trim().toLowerCase();
  const results = [];

  if (scope === 'all' || scope === 'members') {
    (typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS : []).forEach(c => {
      if (!q || c.id.toLowerCase().includes(q) || c.name.toLowerCase().includes(q) || (c.phone || '').includes(q) || (c.fan || '').toLowerCase().includes(q)) {
        results.push({ type: 'Member', id: c.id, title: c.name, detail: `${c.phone} · ${c.fan || 'N/A'} · Bal: ETB ${(c.totalBalance || c.bal || 0).toLocaleString()}`, status: c.kyc || c.status, action: `navTo('paymentView')` });
      }
    });
  }
  if (scope === 'all' || scope === 'loans') {
    (typeof LOAN_FILES !== 'undefined' ? LOAN_FILES : []).forEach(l => {
      if (!q || l.id.toLowerCase().includes(q) || l.customer.toLowerCase().includes(q) || l.product.toLowerCase().includes(q)) {
        results.push({ type: 'Loan File', id: l.id, title: l.customer, detail: `${l.product} · Req: ETB ${l.reqAmt.toLocaleString()} · ${l.stage}`, status: l.status, action: `navTo('loanView')` });
      }
    });
  }
  if (scope === 'all' || scope === 'requests') {
    (typeof LOAN_REQUESTS !== 'undefined' ? LOAN_REQUESTS : []).forEach(r => {
      if (!q || r.id.toLowerCase().includes(q) || r.customer.toLowerCase().includes(q) || r.purpose.toLowerCase().includes(q)) {
        results.push({ type: 'Loan Request', id: r.id, title: r.customer, detail: `${r.purpose} · ETB ${r.amt.toLocaleString()}`, status: r.status, action: `navTo('loanView');openLoanTab('requests')` });
      }
    });
  }

  if (countEl) countEl.textContent = `Showing ${results.length} matching record(s)`;
  tbody.innerHTML = results.slice(0, 25).map(r => `<tr>
    <td><span class="cbs-code-chip">${esc(r.type)}</span></td>
    <td><b>${esc(r.id)}</b></td>
    <td><b>${esc(r.title)}</b></td>
    <td style="font-size:12px;color:var(--mut)">${esc(r.detail)}</td>
    <td><span class="dash-status-pill ${r.status === 'Verified' || r.status === 'Approved' || r.status === 'Disbursed' ? 'ok' : 'review'}">${esc(r.status)}</span></td>
    <td style="text-align:right"><button type="button" class="btn-table-action" onclick="${r.action}">Open</button></td>
  </tr>`).join('') || `<tr><td colspan="6" style="text-align:center;color:var(--mut);padding:18px">No matching records found.</td></tr>`;
}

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

const FIN_TB_DATA = [
  { name: 'Cash and Bank (Parent)', code: '1000', cls: 'Asset', lvl: 0, debit: 12450000, credit: 0 },
  { name: 'Cash on Hand', code: '1001', cls: 'Asset', lvl: 1, debit: 1850000, credit: 0 },
  { name: 'Vault Cash', code: '1002', cls: 'Asset', lvl: 1, debit: 4200000, credit: 0 },
  { name: 'Teller Cash Account', code: '1004', cls: 'Asset', lvl: 1, debit: 640000, credit: 0 },
  { name: 'Cash at Bank (CBE Current)', code: '1008', cls: 'Asset', lvl: 1, debit: 3760000, credit: 0 },
  { name: 'Awash Bank Saving Account', code: '1014', cls: 'Asset', lvl: 1, debit: 2000000, credit: 0 },
  { name: 'Members Loan Portfolio', code: '1100', cls: 'Asset', lvl: 0, debit: 38920000, credit: 0 },
  { name: 'Compulsory & Voluntary Savings', code: '2010', cls: 'Liability', lvl: 0, debit: 0, credit: 44741254.13 },
  { name: 'Paid-Up Share Capital', code: '3010', cls: 'Capital', lvl: 0, debit: 0, credit: 6628745.87 }
];

function renderFinTrialBalance() {
  const tbody = $('#finTbTbody');
  if (!tbody) return;
  const cls = $('#finTbClass')?.value || 'all';
  const skipZero = $('#finTbSkipZero')?.checked;
  const rows = FIN_TB_DATA.filter(r => (cls === 'all' || r.cls === cls) && (!skipZero || r.debit !== 0 || r.credit !== 0));
  tbody.innerHTML = rows.map(r => `<tr style="${r.lvl === 0 ? 'background:#F6F9F8;font-weight:700' : ''}">
    <td style="padding-left:${r.lvl ? '28px' : '12px'}">${r.lvl ? '&#8627; ' : ''}${esc(r.name)}</td>
    <td><span class="cbs-code-chip">${esc(r.code)}</span></td>
    <td style="text-align:right;font-family:'Space Grotesk'">${r.debit.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
    <td style="text-align:right;font-family:'Space Grotesk'">${r.credit.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
  </tr>`).join('');
}

function renderFinDailyTrial() {
  const tbody = $('#finDailyTbTbody');
  if (!tbody) return;
  const daily = [
    { name: 'Cash on Hand', code: '1001', cat: 'Asset', d: 1041990, c: 101292.92 },
    { name: 'Vault Cash', code: '1002', cat: 'Asset', d: 597266.90, c: 580498.00 },
    { name: 'Members Loan', code: '1100', cat: 'Asset', d: 2044257.36, c: 18546.75 },
    { name: 'Compulsory Savings', code: '2010', cat: 'Liability', d: 312000.00, c: 645500.00 }
  ];
  tbody.innerHTML = daily.map(r => `<tr>
    <td><b>${esc(r.name)}</b></td><td><span class="cbs-code-chip">${esc(r.code)}</span></td><td>${esc(r.cat)}</td>
    <td style="text-align:right;font-family:'Space Grotesk'">${r.d.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
    <td style="text-align:right;font-family:'Space Grotesk'">${r.c.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
  </tr>`).join('');
}

function renderFinJournal() {
  const tbody = $('#finJournalTbody');
  if (!tbody) return;
  const q = ($('#finJrnAcc')?.value || '').trim().toLowerCase();
  const entries = [
    { id: 'TR-98412', date: 'Dec 02, 2026', acc: 'VTX0018021 (Abebe Bikila)', br: 'Bole Main', gl: '2010-01', side: 'Credit', amt: 2500 },
    { id: 'TR-98413', date: 'Dec 02, 2026', acc: 'VTX0018020 (Selamawit Girma)', br: 'Kirkos', gl: '1010-01', side: 'Debit', amt: 15000 },
    { id: 'TR-98414', date: 'Dec 02, 2026', acc: 'VTX0018018 (Hanna Tadesse)', br: 'Bole Main', gl: '3010-01', side: 'Credit', amt: 4000 }
  ].filter(e => !q || e.acc.toLowerCase().includes(q) || e.id.toLowerCase().includes(q));
  tbody.innerHTML = entries.map(e => `<tr>
    <td><span class="cbs-code-chip">${esc(e.id)}</span></td><td>${esc(e.date)}</td><td><b>${esc(e.acc)}</b></td><td>${esc(e.br)}</td>
    <td>${esc(e.gl)}</td><td><span class="dash-status-pill ${e.side === 'Credit' ? 'ok' : 'review'}">${esc(e.side)}</span></td>
    <td style="text-align:right;font-family:'Space Grotesk'"><b>${e.amt.toLocaleString(undefined, { minimumFractionDigits: 2 })}</b></td>
  </tr>`).join('');
}

function renderFinCashPos() {
  const tbody = $('#finCashPosTbody');
  if (!tbody) return;
  const q = ($('#finCashSearch')?.value || '').trim().toLowerCase();
  const tills = [
    { name: 'Vertex Main Vault', acc: '10001000', cur: 'ETB', bal: 1195000, deb: 1295000, cred: 100000, off: 'Dawit Bekele', st: 'OPEN' },
    { name: 'Bole Teller Till #01', acc: '10001011', cur: 'ETB', bal: 217000, deb: 217000, cred: 0, off: 'Selamawit T.', st: 'OPEN' },
    { name: 'CBE Clearing Account', acc: '10000001', cur: 'ETB', bal: 3760000, deb: 3800000, cred: 40000, off: 'Tigist Alemu', st: 'OPEN' },
    { name: 'Kirkos Till #02', acc: '10001012', cur: 'ETB', bal: 49893, deb: 51893, cred: 2000, off: 'Yonas Kebede', st: 'CLOSED' }
  ].filter(t => !q || t.name.toLowerCase().includes(q) || t.off.toLowerCase().includes(q));
  tbody.innerHTML = tills.map(t => `<tr>
    <td><b>${esc(t.name)}</b></td><td><span class="cbs-code-chip">${esc(t.acc)}</span></td><td>${esc(t.cur)}</td>
    <td style="text-align:right;font-family:'Space Grotesk'"><b>${t.bal.toLocaleString()}</b></td>
    <td style="text-align:right">${t.deb.toLocaleString()}</td><td style="text-align:right">${t.cred.toLocaleString()}</td>
    <td>${esc(t.off)}</td><td><span class="dash-status-pill ${t.st === 'OPEN' ? 'ok' : 'warn'}">${esc(t.st)}</span></td>
  </tr>`).join('');
}

function renderFinGlReport() {
  const tbody = $('#finGlReportTbody');
  if (!tbody) return;
  const gl = $('#finGlSelect')?.value || 'all';
  const rows = [
    { date: 'Dec 02, 2026', code: '1010-01', name: 'Cash on Hand', ref: 'TR-98412', d: 2500, c: 0 },
    { date: 'Dec 02, 2026', code: '2010-01', name: 'Compulsory Savings', ref: 'TR-98412', d: 0, c: 2500 },
    { date: 'Dec 02, 2026', code: '1200-01', name: 'Member Loans', ref: 'LN-2026-102', d: 50000, c: 0 }
  ].filter(r => gl === 'all' || r.code === gl);
  tbody.innerHTML = rows.map(r => `<tr>
    <td>${esc(r.date)}</td><td><span class="cbs-code-chip">${esc(r.code)}</span></td><td><b>${esc(r.name)}</b></td><td>${esc(r.ref)}</td>
    <td style="text-align:right">${r.d.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
    <td style="text-align:right">${r.c.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
  </tr>`).join('');
}

const FIN_DIVIDENDS = [
  { by: 'Dawit Bekele (Mgr)', amt: 48000, acc: '3010-01 · Share Pool', desc: 'FY 2026 Interim Dividend (12%)', status: 'PENDING' },
  { by: 'Selamawit T.', amt: 12500, acc: '3010-02 · Founder Shares', desc: 'Q3 Share Dividend Allocation', status: 'DISBURSED' }
];
function renderFinDividends() {
  const tbody = $('#finDividendsTbody');
  if (!tbody) return;
  tbody.innerHTML = FIN_DIVIDENDS.map((d, i) => `<tr>
    <td><b>${esc(d.by)}</b></td><td><b>ETB ${d.amt.toLocaleString()}</b></td><td><span class="cbs-code-chip">${esc(d.acc)}</span></td><td>${esc(d.desc)}</td>
    <td><span class="dash-status-pill ${d.status === 'DISBURSED' ? 'ok' : 'review'}">${esc(d.status)}</span></td>
    <td style="text-align:right">${d.status === 'PENDING' ? `<button type="button" class="btn-table-action" onclick="FIN_DIVIDENDS[${i}].status='DISBURSED';renderFinDividends();showToast('Dividend disbursed to member accounts')">Disburse</button>` : '—'}</td>
  </tr>`).join('');
}
function declareNewDividend() {
  FIN_DIVIDENDS.unshift({ by: 'Current Staff', amt: 25000, acc: '3010-01 · Share Pool', desc: 'New Declared Share Dividend', status: 'PENDING' });
  renderFinDividends();
  showToast('New Share Dividend batch declared');
}

const FIN_ASSETS = [
  { name: 'Branch Server & Biometric Kit', code: 'AST-101', open: 180000, dep: 18000, close: 162000, rate: '10%', method: 'STRAIGHT_LINE', status: 'ACTIVE' },
  { name: 'HP Teller Workstations (x6)', code: 'AST-102', open: 240000, dep: 36000, close: 204000, rate: '15%', method: 'STRAIGHT_LINE', status: 'ACTIVE' },
  { name: 'Branch Toyota Pickup', code: 'AST-103', open: 2000000, dep: 252525, close: 1747475, rate: '10%', method: 'DECLINING_BALANCE', status: 'ACTIVE' }
];
function renderFinAssets() {
  const tbody = $('#finAssetsTbody');
  if (!tbody) return;
  tbody.innerHTML = FIN_ASSETS.map(a => `<tr>
    <td><b>${esc(a.name)}</b></td><td><span class="cbs-code-chip">${esc(a.code)}</span></td>
    <td style="text-align:right">${a.open.toLocaleString()}</td><td style="text-align:right">${a.dep.toLocaleString()}</td>
    <td style="text-align:right"><b>${a.close.toLocaleString()}</b></td><td>${esc(a.rate)}</td><td>${esc(a.method)}</td>
    <td><span class="dash-status-pill ok">${esc(a.status)}</span></td>
  </tr>`).join('');
}
function addNewFixedAsset() {
  FIN_ASSETS.unshift({ name: 'New Office Teller Terminal', code: 'AST-' + Math.floor(104 + Math.random() * 90), open: 65000, dep: 0, close: 65000, rate: '10%', method: 'STRAIGHT_LINE', status: 'ACTIVE' });
  renderFinAssets();
  showToast('New Fixed Asset registered');
}

function renderFinIncome() {
  const tbody = $('#finIncomeTbody');
  if (!tbody) return;
  const rows = [
    { name: 'Loan Interest Income (Group & Salary)', code: '4001', d: 0, c: 3840000 },
    { name: 'Service & Registration Fees', code: '4101', d: 0, c: 420500 },
    { name: 'Penalty & Late Fee Income', code: '4201', d: 0, c: 560000 }
  ];
  tbody.innerHTML = rows.map(r => `<tr>
    <td><b>${esc(r.name)}</b></td><td><span class="cbs-code-chip">${esc(r.code)}</span></td>
    <td style="text-align:right">${r.d.toLocaleString(undefined, { minimumFractionDigits: 2 })}</td>
    <td style="text-align:right"><b>${r.c.toLocaleString(undefined, { minimumFractionDigits: 2 })}</b></td>
  </tr>`).join('');
}

function openClosingTab(tab) {
  if ($('#closingPaneEod')) $('#closingPaneEod').hidden = (tab !== 'eod');
  if ($('#closingPaneEom')) $('#closingPaneEom').hidden = (tab !== 'eom');
  if ($('#closingPaneEoy')) $('#closingPaneEoy').hidden = (tab !== 'eoy');
  if (tab === 'eoy') renderEoyChecklist(false);
}

const EOY_STEPS = [
  '1. No Future Year', '2. Financial Year Ended', '3. Not Already Closed',
  '4. June Month Closed', '5. No Pending Transactions', '6. No Pending Customers',
  '7. No Pending Loans', '8. No Pending Accounts', '9. No Pending Share Accounts'
];
function renderEoyChecklist(passed) {
  const grid = $('#eoyChecklistGrid');
  if (!grid) return;
  grid.innerHTML = EOY_STEPS.map(s => `<div style="padding:10px 12px;border-radius:10px;background:${passed ? '#ECFDF5' : '#F6F9F8'};border:1px solid ${passed ? 'rgba(0,200,100,0.28)' : 'rgba(21,79,75,0.1)'};display:flex;justify-content:space-between;align-items:center">
    <span style="font-size:12.5px;font-weight:700;color:var(--ink)">${esc(s)}</span>
    <span class="dash-status-pill ${passed ? 'ok' : 'review'}">${passed ? 'Passed' : 'Pending'}</span>
  </div>`).join('');
}
function runEoyPreChecks() {
  renderEoyChecklist(true);
  showToast('All 9 Year-End Pre-Closing Checks passed!');
}

function renderAllFinanceModules() {
  renderFinTrialBalance();
  renderFinDailyTrial();
  renderFinJournal();
  renderFinCashPos();
  renderFinGlReport();
  renderFinDividends();
  renderFinAssets();
  renderFinIncome();
  renderEoyChecklist(false);
}

/* ============================================================================
   8-MODULE AUDITING SUITE (BRANCH & HO RECONCILIATION)
   ============================================================================ */
let currentAuditTab = 'overview';
let currentAuditCat = 'Deposits';

const AUDIT_ITEMS = [
  { id: 'NCD941082507', cat: 'Deposits', cust: 'Abebe Bikila Desta', acc: 'VTX0018021', date: 'Dec 02, 2026', bBal: 18450, deb: 0, cred: 20000, eBal: 38450, maker: 'Selamawit-TMF', checker: 'AUTO', manual: 'No', office: 'Bole Main', auditState: 'Audited' },
  { id: 'NCD126397496', cat: 'Deposits', cust: 'Selamawit Girma Kebede', acc: 'VTX0018020', date: 'Dec 02, 2026', bBal: 24200, deb: 0, cred: 15000, eBal: 39200, maker: 'Dawit-TMF', checker: 'AUTO', manual: 'No', office: 'Bole Main', auditState: 'Audited' },
  { id: 'NCD591871505', cat: 'Deposits', cust: 'Genet Alamye Tegegne', acc: '4000103', date: 'Dec 01, 2026', bBal: 25000, deb: 0, cred: 40000, eBal: 65000, maker: 'Oli-TMF', checker: 'AUTO', manual: 'No', office: 'Kirkos', auditState: 'Discrepant' },
  { id: 'SHD641158729', cat: 'Deposits', cust: 'Ayalneh Addis', acc: 'VTX0018025', date: 'Dec 01, 2026', bBal: 9000, deb: 0, cred: 8000, eBal: 17000, maker: 'Tewos-TMF', checker: 'AUTO', manual: 'No', office: 'Piassa', auditState: 'Discrepant' },
  { id: 'NCW160192060', cat: 'Withdrawals', cust: 'Dawit Yohannes Mengistu', acc: 'VTX0018019', date: 'Dec 02, 2026', bBal: 32000, deb: 12000, cred: 0, eBal: 20000, maker: 'Selamawit-TMF', checker: 'Dawit-Mgr', manual: 'Yes', office: 'Bole Main', auditState: 'Unaudited' },
  { id: 'TRN882019441', cat: 'Transfers', cust: 'Hanna Tadesse Alemu', acc: 'VTX0018018', date: 'Dec 02, 2026', bBal: 45000, deb: 5000, cred: 0, eBal: 40000, maker: 'Selamawit-TMF', checker: 'AUTO', manual: 'No', office: 'Bole Main', auditState: 'Unaudited' }
];

function openAuditTab(tab, btn) {
  currentAuditTab = tab;
  $$('#auditSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.auditTab === tab));
  if (!btn) {
    const b = $(`#auditSubBar .pay-sub-btn[data-audit-tab="${tab}"]`);
    if (b) b.classList.add('active');
  }
  const isOv = (tab === 'overview' || tab === 'hoOverview');
  const isHo = tab.startsWith('ho');
  if ($('#auditPaneOverview')) $('#auditPaneOverview').hidden = !isOv;
  if ($('#auditPaneList')) $('#auditPaneList').hidden = isOv;
  if ($('#auditOvOffice')) $('#auditOvOffice').hidden = !isHo;
  if ($('#auditListOffice')) $('#auditListOffice').hidden = !isHo;

  if (isOv) {
    if ($('#auditOvTitle')) $('#auditOvTitle').textContent = isHo ? 'HQ / Head Office Audit Report' : 'Branch Audit Report';
    renderAuditOverview();
  } else {
    renderAuditList();
  }
}

function setAuditCat(btn, cat) {
  currentAuditCat = cat;
  $$('#auditCatTabs .pay-inner-tab').forEach(b => b.classList.remove('active'));
  if (btn) btn.classList.add('active');
  renderAuditList();
}

function renderAuditOverview() {
  const isHo = (currentAuditTab === 'hoOverview');
  const rows = isHo ? [
    { type: 'Deposit transactions', total: 947, exact: 42, disc: 4, unaud: 901 },
    { type: 'Withdrawal transactions', total: 169, exact: 12, disc: 0, unaud: 157 },
    { type: 'Transfer transactions', total: 130, exact: 8, disc: 0, unaud: 122 },
    { type: 'Share Withdrawals', total: 13, exact: 2, disc: 0, unaud: 11 },
    { type: 'Share Transfers', total: 5, exact: 1, disc: 0, unaud: 4 },
    { type: 'Till Transfer', total: 96, exact: 14, disc: 0, unaud: 82 },
    { type: 'Mass Transfers', total: 69, exact: 5, disc: 0, unaud: 64 }
  ] : [
    { type: 'Deposit transactions', total: 649, exact: 37, disc: 4, unaud: 608 },
    { type: 'Withdrawal transactions', total: 169, exact: 1, disc: 0, unaud: 168 },
    { type: 'Transfer transactions', total: 80, exact: 0, disc: 0, unaud: 80 },
    { type: 'Share Withdrawals', total: 11, exact: 0, disc: 0, unaud: 11 },
    { type: 'Share Transfers', total: 2, exact: 1, disc: 0, unaud: 1 },
    { type: 'Till Transfer', total: 63, exact: 0, disc: 0, unaud: 63 },
    { type: 'Mass Transfers', total: 66, exact: 0, disc: 0, unaud: 66 }
  ];
  const tot = rows.reduce((s, r) => s + r.total, 0);
  const ex = rows.reduce((s, r) => s + r.exact, 0);
  const di = rows.reduce((s, r) => s + r.disc, 0);
  const un = rows.reduce((s, r) => s + r.unaud, 0);
  const pct = tot ? (((ex + di) / tot) * 100).toFixed(2) : '0.00';
  if ($('#auditKpiTotal')) $('#auditKpiTotal').textContent = tot.toLocaleString();
  if ($('#auditKpiExact')) $('#auditKpiExact').textContent = ex.toLocaleString();
  if ($('#auditKpiDisc')) $('#auditKpiDisc').textContent = di.toLocaleString();
  if ($('#auditKpiUnaud')) $('#auditKpiUnaud').textContent = un.toLocaleString();
  if ($('#auditCovPct')) $('#auditCovPct').textContent = pct + '%';
  if ($('#auditCovBar')) $('#auditCovBar').style.width = Math.min(100, parseFloat(pct)) + '%';
  if ($('#auditDiscCount')) $('#auditDiscCount').textContent = AUDIT_ITEMS.filter(x => x.auditState === 'Discrepant').length;

  const tbody = $('#auditOvTbody');
  if (!tbody) return;
  tbody.innerHTML = rows.map(r => {
    const rp = r.total ? (((r.exact + r.disc) / r.total) * 100).toFixed(2) : '0.00';
    return `<tr><td><b>${esc(r.type)}</b></td><td style="text-align:right">${r.total.toLocaleString()}</td><td style="text-align:right;color:#065F46;font-weight:700">${r.exact}</td><td style="text-align:right;color:#DC2626;font-weight:700">${r.disc}</td><td style="text-align:right">${r.unaud}</td><td style="text-align:right"><b>${rp}%</b></td></tr>`;
  }).join('') + `<tr style="background:#F1F8F6;font-weight:800"><td>Total</td><td style="text-align:right">${tot.toLocaleString()}</td><td style="text-align:right">${ex}</td><td style="text-align:right">${di}</td><td style="text-align:right">${un}</td><td style="text-align:right">${pct}%</td></tr>`;
}

function renderAuditList() {
  const tbody = $('#auditListTbody');
  if (!tbody) return;
  const stateMap = { audited: 'Audited', hoAudited: 'Audited', discrepant: 'Discrepant', hoDiscrepant: 'Discrepant', unaudited: 'Unaudited', hoUnaudited: 'Unaudited' };
  const targetState = stateMap[currentAuditTab] || 'Audited';
  const isHo = currentAuditTab.startsWith('ho');
  const office = isHo ? ($('#auditListOffice')?.value || 'all') : 'all';
  const man = $('#auditManualFilter')?.value || 'all';
  const q = ($('#auditListSearch')?.value || '').trim().toLowerCase();

  if ($('#auditListTitle')) $('#auditListTitle').textContent = `${isHo ? 'HO ' : ''}${targetState} ${currentAuditCat}`;
  if ($('#auditListSub')) $('#auditListSub').textContent = targetState === 'Audited'
    ? 'Transactions that are exactly the same as physical tickets'
    : targetState === 'Discrepant' ? 'Transactions discrepant from physical tickets' : 'Pending transactions awaiting ticket audit';

  const rows = AUDIT_ITEMS.filter(x =>
    x.auditState === targetState &&
    (currentAuditCat === 'Deposits' ? x.cat === 'Deposits' : x.cat === currentAuditCat || currentAuditCat === 'Customers' || currentAuditCat === 'Accounts') &&
    (office === 'all' || x.office === office) &&
    (man === 'all' || x.manual === man) &&
    (!q || x.id.toLowerCase().includes(q) || x.cust.toLowerCase().includes(q) || x.acc.toLowerCase().includes(q))
  );

  tbody.innerHTML = rows.map(r => {
    const idx = AUDIT_ITEMS.indexOf(r);
    const pillCls = r.auditState === 'Audited' ? 'ok' : r.auditState === 'Discrepant' ? 'warn' : 'review';
    return `<tr>
      <td><span class="cbs-code-chip">${esc(r.id)}</span></td>
      <td><b>${esc(r.cust)}</b></td>
      <td>${esc(r.acc)}</td>
      <td style="font-size:11.5px;color:var(--mut)">${esc(r.date)}</td>
      <td style="text-align:right">${r.bBal.toLocaleString()}</td>
      <td style="text-align:right">${r.deb ? r.deb.toLocaleString() : '—'}</td>
      <td style="text-align:right">${r.cred ? r.cred.toLocaleString() : '—'}</td>
      <td style="text-align:right"><b>${r.eBal.toLocaleString()}</b></td>
      <td style="font-size:11.5px">${esc(r.maker)}</td>
      <td style="font-size:11.5px">${esc(r.checker)}</td>
      <td>${esc(r.manual)}</td>
      <td><span class="dash-status-pill ${pillCls}">${esc(r.auditState)}</span></td>
      <td style="text-align:right;display:flex;gap:4px;justify-content:flex-end">
        ${r.auditState !== 'Audited' ? `<button type="button" class="btn-table-action" onclick="markAuditItem(${idx},'Audited')">Verify Exact</button>` : ''}
        ${r.auditState !== 'Discrepant' ? `<button type="button" class="btn-table-action" style="color:#DC2626" onclick="markAuditItem(${idx},'Discrepant')">Flag</button>` : ''}
      </td>
    </tr>`;
  }).join('') || `<tr><td colspan="13" style="text-align:center;color:var(--mut);padding:20px">No ${esc(targetState.toLowerCase())} records in <b>${esc(currentAuditCat)}</b>.</td></tr>`;
}

function markAuditItem(idx, newState) {
  if (!AUDIT_ITEMS[idx]) return;
  AUDIT_ITEMS[idx].auditState = newState;
  showToast(`${AUDIT_ITEMS[idx].id} marked as ${newState}`);
  renderAuditOverview();
  renderAuditList();
}

/* ============================================================================
   13-MODULE CORE BANKING REPORTS SUITE
   ============================================================================ */
let currentRepTab = 'finRep';

const REPORT_CATALOGS = {
  finRep: {
    title: 'Financial Reports',
    sub: 'General Ledger, Balance Sheet, Cash Flow, Liquidity, Income & P&L',
    items: [
      { id: 'trial', name: 'Trial Balance', desc: 'Balances of all general ledger accounts at a specific point in time.' },
      { id: 'dailyTrial', name: 'Daily Trial Balance', desc: 'Captures the balances of all GL accounts on a daily basis.' },
      { id: 'balanceSheet', name: 'Balance Sheet', desc: 'Snapshot of Assets, Liabilities, and Equity at a specific date.' },
      { id: 'expenseSum', name: 'Expense Summary', desc: 'Detailed overview of operating and interest expenses over a period.' },
      { id: 'cashFlow', name: 'Cash Flow', desc: 'Tracks the movement of cash in and out across Operating & Financing.' },
      { id: 'teller', name: 'Cash Position', desc: 'Total cash and cash equivalents on hand or in bank accounts.' },
      { id: 'cashLiq', name: 'Cash Liquidity', desc: 'Liquid assets against savings deposits (NBE liquidity ratio & maturity ladder).' },
      { id: 'income', name: 'Income Statement', desc: 'Summarizes revenues, expenses, and profits over a specific period.' },
      { id: 'pl', name: 'Profit & Loss', desc: 'Detailed P&L performance and net income before taxes.' }
    ]
  },
  loanRep: {
    title: 'Loan Reports',
    sub: 'Portfolio quality, aging, delinquency, collection sheets & PAR',
    items: [
      { id: 'par', name: 'Loan Portfolio & PAR Reports', desc: 'Portfolio at Risk (1-30, 31-90, 90+ days) and provisioning.' },
      { id: 'loanAging', name: 'Loan Aging Reports', desc: 'Classifies active loan files by days past due.' },
      { id: 'delinq', name: 'Delinquency Reports', desc: 'Borrowers who have missed scheduled installment payments.' },
      { id: 'loanBook', name: 'Loan Book Analysis', desc: 'Quality, performance, and sector risk of issued loans.' },
      { id: 'collPlan', name: 'Loan Collection Plan', desc: 'Recovery strategy, officer targets, and upcoming due dates.' },
      { id: 'collSheet', name: 'Loan Collection Sheet', desc: 'Structured daily/monthly repayment & installment schedule.' },
      { id: 'lossRes', name: 'Loan Loss Reserve Report', desc: 'NBE statutory provisions for potential loan losses.' },
      { id: 'loanStatus', name: 'Loan Status Report', desc: 'Applied, committee-reviewed, approved, and disbursed loans.' },
      { id: 'loanDisb', name: 'Loan Disbursement Report', desc: 'Detailed breakdown of newly disbursed loans by product.' },
      { id: 'closedLoans', name: 'Closed, Write-Off & Waive-Off Loans', desc: 'Fully paid-off, written-off, or partially waived loan accounts.' }
    ]
  },
  hoRep: {
    title: 'Head Office Reports',
    sub: 'Cross-branch consolidated loan, reconciliation, GL, and exception reports',
    items: [
      { id: 'par', name: 'Loans Past Contract Period — Still Open', desc: 'Loans past final installment due date across all branches.' },
      { id: 'hoRecon', name: 'Loan Reconciliation & Payment Exceptions', desc: 'Failed payments & incomplete postings across branches.' },
      { id: 'loanAging', name: 'Consolidated Loan Aging & Delinquency', desc: 'Institution-wide overdue aging buckets.' },
      { id: 'hoJournal', name: 'Posting Journal & GL Reports', desc: 'Consolidated accrual, interest, and GL postings.' },
      { id: 'shares', name: 'Dividends & Asset Management', desc: 'Consolidated share dividends and fixed asset depreciation.' },
      { id: 'diffTrack', name: 'Difference Trackers Report', desc: 'Discrepancies in accounts, loans, and transactions.' }
    ]
  },
  hoFin: {
    title: 'Head Office Finance',
    sub: 'Institution-wide Trial Balance, Liquidity, Central Closing & Settlement',
    items: [
      { id: 'trial', name: 'HQ Trial Balance & Daily Trial Balance', desc: 'Consolidated GL balances across all branches.' },
      { id: 'balanceSheet', name: 'HQ Balance Sheet & Expense Summary', desc: 'Institution-wide financial position and expenses.' },
      { id: 'cashLiq', name: 'HQ Cash Liquidity & Cash Position', desc: 'Institution-wide liquidity ratio and maturity ladder.' },
      { id: 'centralClose', name: 'Central Closing (EOD / EOM / EOY)', desc: 'Run central closing snapshots for all branches at once.' },
      { id: 'hoSettle', name: 'Settlement & Reconciliation', desc: 'Scan transactions for improper postings with maker-checker.' }
    ]
  },
  nbeRep: {
    title: 'NBE Regulatory Reports',
    sub: 'National Bank of Ethiopia & Cooperative Agency statutory filings',
    items: [
      { id: 'nbeSector', name: 'Loan Disbursement By Sector', desc: 'Total amount disbursed grouped by economic sector.' },
      { id: 'nbeProd', name: 'Loan Disbursement By Product', desc: 'Disbursements grouped by Salary, SME, Housing & Emergency.' },
      { id: 'nbeGender', name: 'Loan Distribution By Gender & Disability', desc: 'Access to credit across male, female, and PWD borrowers.' },
      { id: 'par', name: 'Loan Aging & Loss Provision Report', desc: 'NBE statutory classification and loss provisioning.' },
      { id: 'nbeTop', name: 'Top Borrowing Groups & Individuals', desc: 'Single-borrower exposure & top credit concentrations.' },
      { id: 'trial', name: 'NBE Trial Balance, Balance Sheet & Liquidity', desc: 'Statutory financial statements for NBE submission.' }
    ]
  },
  amlRep: {
    title: 'AML & Compliance Reports',
    sub: 'Anti-Money Laundering monitoring, thresholds, and suspicious activity cases',
    items: [
      { id: 'amlDash', name: 'AML Monitoring Dashboard', desc: 'Real-time risk distribution, large cash (>ETB 100K) & structuring alerts.' },
      { id: 'amlCfg', name: 'AML Threshold Configuration', desc: 'Cash threshold (ETB 100,000), velocity rules & PEP screening.' },
      { id: 'amlCases', name: 'AML Investigation Cases', desc: 'Review flagged activity, investigation notes & STR filing status.' }
    ]
  }
};

function openRepTab(tab, btn) {
  currentRepTab = tab;
  $$('#repSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b.dataset.repTab === tab));
  if (!btn) {
    const b = $(`#repSubBar .pay-sub-btn[data-rep-tab="${tab}"]`);
    if (b) b.classList.add('active');
  }
  const panes = ['repPaneCatalog', 'repPaneOfficeGls', 'repPaneMobile', 'repPaneTrxn', 'repPaneEntity'];
  panes.forEach(id => { if ($('#' + id)) $('#' + id).hidden = true; });

  if (REPORT_CATALOGS[tab]) {
    $('#repPaneCatalog').hidden = false;
    renderRepCatalog();
  } else if (tab === 'officeGls') {
    $('#repPaneOfficeGls').hidden = false;
    renderRepOfficeGls();
  } else if (tab === 'mobileRep') {
    $('#repPaneMobile').hidden = false;
  } else if (tab === 'trxnRep') {
    $('#repPaneTrxn').hidden = false;
  } else {
    $('#repPaneEntity').hidden = false;
    renderRepEntity();
  }
}

function renderRepCatalog() {
  const cat = REPORT_CATALOGS[currentRepTab];
  if (!cat) return;
  if ($('#repCatTitle')) $('#repCatTitle').textContent = cat.title;
  if ($('#repCatSub')) $('#repCatSub').textContent = cat.sub;
  const q = ($('#repCatSearch')?.value || '').trim().toLowerCase();
  const items = cat.items.filter(i => !q || i.name.toLowerCase().includes(q) || i.desc.toLowerCase().includes(q));
  const grid = $('#repCatalogGrid');
  if (grid) {
    grid.className = 'pro-tile-grid';
    const docSvg = `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/></svg>`;
    const tones = ['', 'teal', 'sky', 'amber'];
    grid.innerHTML = items.map((i, idx) => `
      <button type="button" class="pro-tile" onclick="previewDynamicReport('${esc(i.name)}','${esc(i.desc)}','${esc(i.id)}')">
        <div class="pro-tile-ico ${tones[idx % tones.length]}">${docSvg}</div>
        <div class="pro-tile-body">
          <div class="pro-tile-title">${esc(i.name)}</div>
          <div class="pro-tile-sub">${esc(i.desc)}</div>
        </div>
        <span class="pro-tile-chev">&rsaquo;</span>
      </button>`).join('');
  }
  if (items.length && typeof previewCbsReport === 'function') {
    previewDynamicReport(items[0].name, items[0].desc, items[0].id);
  }
}

function previewDynamicReport(name, desc, id) {
  if (id && ['trial', 'par', 'teller', 'shares'].includes(id)) {
    previewCbsReport(id);
    if ($('#cbsReportTitle')) $('#cbsReportTitle').textContent = name;
    return;
  }
  if ($('#cbsReportTitle')) $('#cbsReportTitle').textContent = name;
  if ($('#cbsReportSub')) $('#cbsReportSub').textContent = `${desc} · Generated Dec 02, 2026`;
  const body = $('#cbsReportBody');
  if (!body) return;
  body.innerHTML = `<div class="dash-table-responsive"><table class="dash-table">
    <thead><tr><th>Code / Ref</th><th>Category / Metric</th><th>Branch</th><th style="text-align:right">Count / Ratio</th><th style="text-align:right">Amount (ETB)</th></tr></thead>
    <tbody>
      <tr><td><span class="cbs-code-chip">RPT-01</span></td><td><b>Primary Portfolio / GL Total</b></td><td>All Branches</td><td style="text-align:right">100%</td><td style="text-align:right"><b>51,370,000.00</b></td></tr>
      <tr><td><span class="cbs-code-chip">RPT-02</span></td><td>Bole Main Branch Contribution</td><td>Bole Main</td><td style="text-align:right">64.2%</td><td style="text-align:right">32,979,540.00</td></tr>
      <tr><td><span class="cbs-code-chip">RPT-03</span></td><td>Kirkos &amp; Piassa Branches</td><td>Regional</td><td style="text-align:right">35.8%</td><td style="text-align:right">18,390,460.00</td></tr>
    </tbody>
  </table></div>`;
}

function renderRepOfficeGls() {
  const tbody = $('#repOfficeGlsTbody');
  if (!tbody) return;
  const off = $('#repGlOffice')?.value || 'all';
  const q = ($('#repGlName')?.value || '').trim().toLowerCase();
  const rows = [
    { desc: 'Cash on Hand', acc: '1010-01', side: 'Debit', off: 'Bole Main', d: 1850000, c: 210000, bal: 1640000 },
    { desc: 'Compulsory Savings', acc: '2010-01', side: 'Credit', off: 'Bole Main', d: 420000, c: 28400000, bal: 27980000 },
    { desc: 'Member Loans', acc: '1200-01', side: 'Debit', off: 'Kirkos', d: 14200000, c: 1200000, bal: 13000000 },
    { desc: 'Share Capital Pool', acc: '3010-01', side: 'Credit', off: 'Piassa', d: 0, c: 2450000, bal: 2450000 }
  ].filter(r => (off === 'all' || r.off === off) && (!q || r.desc.toLowerCase().includes(q) || r.acc.includes(q)));
  tbody.innerHTML = rows.map(r => `<tr>
    <td><b>${esc(r.desc)}</b></td><td><span class="cbs-code-chip">${esc(r.acc)}</span></td><td>${esc(r.side)}</td><td>${esc(r.off)}</td>
    <td style="text-align:right">${r.d.toLocaleString()}</td><td style="text-align:right">${r.c.toLocaleString()}</td>
    <td style="text-align:right"><b>${r.bal.toLocaleString()}</b></td>
  </tr>`).join('');
}

function renderRepEntity() {
  const title = $('#repEntityTitle'), sub = $('#repEntitySub'), body = $('#repEntityBody');
  if (!body) return;
  if (currentRepTab === 'custRep') {
    title.textContent = 'Customers Report & Demographics';
    sub.textContent = 'Gender, Disability Status, and KYC Change Audit (Phone, Photo, Signature)';
    body.innerHTML = `<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:10px;margin-bottom:14px">
      <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)"><div style="font-size:11px;font-weight:700;color:var(--mut)">MALE MEMBERS</div><div style="font-size:20px;font-weight:800;color:var(--pri)">58.4% (829)</div></div>
      <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)"><div style="font-size:11px;font-weight:700;color:var(--mut)">FEMALE MEMBERS</div><div style="font-size:20px;font-weight:800;color:#DB2777">41.6% (591)</div></div>
      <div style="padding:12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1)"><div style="font-size:11px;font-weight:700;color:var(--mut)">KYC CHANGES (30D)</div><div style="font-size:20px;font-weight:800;color:var(--ink)">14 Verified</div></div>
    </div>`;
  } else if (currentRepTab === 'acctRep') {
    title.textContent = 'Accounts Report (Date Range, Amount Range & Top Depositors)';
    sub.textContent = 'Savings accounts, reserved pre-loan funds, and top depositor rankings';
    body.innerHTML = `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>Account No.</th><th>Customer Name</th><th>Category</th><th style="text-align:right">Balance (ETB)</th><th>Branch</th><th>Status</th></tr></thead><tbody>
      ${(typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS.slice(0, 5) : []).map(c => `<tr><td><span class="cbs-code-chip">SAV-1000-${c.id.slice(-4)}</span></td><td><b>${esc(c.name)}</b></td><td>Compulsory Savings</td><td style="text-align:right"><b>${(c.totalBalance || c.bal || 0).toLocaleString()}</b></td><td>${esc(c.branch || 'Bole Main')}</td><td><span class="dash-status-pill ok">ACTIVE</span></td></tr>`).join('')}
    </tbody></table></div>`;
  } else if (currentRepTab === 'shareRep') {
    title.textContent = 'Shares Report (Date Range, Amount Range & Top Shareholders)';
    sub.textContent = 'Paid-up share capital and member equity distribution';
    previewCbsReport('shares');
    body.innerHTML = $('#cbsReportBody').innerHTML;
  } else {
    title.textContent = 'Onboarding & Origination Summary';
    sub.textContent = 'Customer onboarding, loan origination, and new savings & share accounts';
    body.innerHTML = `<div class="dash-table-responsive"><table class="dash-table"><thead><tr><th>Gender / Segment</th><th>New Customers (Month)</th><th>New Savings Accounts</th><th>New Share Accounts</th><th>With Disabilities</th></tr></thead><tbody>
      <tr><td><b>Male</b></td><td>142</td><td>168</td><td>142</td><td>4</td></tr>
      <tr><td><b>Female</b></td><td>118</td><td>139</td><td>118</td><td>3</td></tr>
      <tr style="background:#F1F8F6;font-weight:800"><td>Grand Total</td><td>260</td><td>307</td><td>260</td><td>7</td></tr>
    </tbody></table></div>`;
  }
}

/* ============================================================================
   BUY / ALLOCATE MEMBER SHARES (ACCOUNT NO. SEARCH — NO AUTO-ASSIGN)
   ============================================================================ */
let selectedShareMember = null;

function openBuySharesModal() {
  selectedShareMember = null;
  document.getElementById('buySharesModal')?.remove();
  const modal = document.createElement('div');
  modal.id = 'buySharesModal';
  modal.style.cssText = 'position:fixed;inset:0;background:rgba(7,35,32,0.45);backdrop-filter:blur(4px);z-index:990;display:flex;align-items:center;justify-content:center;padding:16px';
  modal.innerHTML = `<div style="width:100%;max-width:420px;background:#fff;border-radius:18px;padding:22px;box-shadow:0 24px 60px rgba(7,35,32,0.25)">
    <div style="font-size:16px;font-weight:800;color:var(--ink)">Buy / Allocate Member Shares</div>
    <div style="font-size:12px;color:var(--mut);margin-top:2px;margin-bottom:14px">Search member by Account No., Member ID, Name, or Phone</div>
    <div class="pay-field" style="margin-bottom:10px">
      <label>Account No. / Member Search *</label>
      <div style="display:flex;gap:6px">
        <input class="pay-input" id="shareSearchInp" placeholder="Enter Account No. (e.g. VTX0018021 or 10008021)" onkeydown="if(event.key==='Enter'){event.preventDefault();lookupShareMember()}">
        <button type="button" class="btn p" style="padding:0 14px" onclick="lookupShareMember()">Lookup</button>
      </div>
      <div id="shareMemberPreview" style="margin-top:8px;padding:10px 12px;border-radius:10px;background:#F6F9F8;border:1px solid rgba(21,79,75,0.1);font-size:12px;color:var(--mut)">No member selected. Enter Account No. and click Lookup.</div>
    </div>
    <div class="pay-field" style="margin-bottom:10px">
      <label>Share Category</label>
      <select class="pay-input" id="shareCatInp"><option>MEMBERS SHARE</option><option>FOUNDER SHARE</option><option>PREFERRED SHARE</option></select>
    </div>
    <div class="pay-field" style="margin-bottom:16px">
      <label>Number of Shares (ETB 1,000 / share)</label>
      <input class="pay-input" id="shareQtyInp" type="number" value="5" min="1">
    </div>
    <div style="display:flex;justify-content:flex-end;gap:8px">
      <button type="button" class="btn-table-action" onclick="document.getElementById('buySharesModal').remove()">Cancel</button>
      <button type="button" class="btn p" onclick="confirmBuyShares()">Confirm Share Purchase</button>
    </div>
  </div>`;
  document.body.appendChild(modal);
}

function lookupShareMember() {
  const q = (document.getElementById('shareSearchInp')?.value || '').trim().toLowerCase();
  const box = document.getElementById('shareMemberPreview');
  if (!box) return;
  if (!q) {
    selectedShareMember = null;
    box.innerHTML = 'Please enter an Account No., Member ID, Name, or Phone.';
    return;
  }
  const found = (typeof REG_CUSTOMERS !== 'undefined' ? REG_CUSTOMERS : []).find(c =>
    (c.id || '').toLowerCase().includes(q) ||
    ('1000' + (c.id || '').slice(-4)).includes(q) ||
    (c.name || '').toLowerCase().includes(q) ||
    (c.phone || '').includes(q)
  );
  if (!found) {
    selectedShareMember = null;
    box.innerHTML = `<span style="color:#DC2626;font-weight:700">No member found for "${esc(q)}"</span>`;
    return;
  }
  selectedShareMember = found;
  box.innerHTML = `<b style="color:var(--pri)">${esc(found.name)}</b> (${esc(found.id)}) &bull; SAV-1000-${esc(found.id.slice(-4))} &bull; ${esc(found.phone)}`;
}

function confirmBuyShares() {
  if (!selectedShareMember) {
    showToast('Please search and select a member by Account No. first!');
    return;
  }
  const qty = Math.max(1, parseInt(document.getElementById('shareQtyInp')?.value || '1', 10));
  const amt = qty * 1000;
  document.getElementById('buySharesModal')?.remove();
  showToast(`Allocated ${qty} share(s) (ETB ${amt.toLocaleString()}) to ${selectedShareMember.name}`);
}
