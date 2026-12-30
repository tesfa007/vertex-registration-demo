// Profile > About: contact details from Organization settings and the active branches, also for the branch map.
// Load after customer-messages.js.
(function () {
  'use strict';
  const wrap = document.querySelector('.branch-section-wrap'), about = document.querySelector('.about-vertex-hero-card'), { esc } = window.vxApp || {};
  if (!wrap || !about || !esc) return;
  const css = document.createElement('style');
  css.textContent = `#vxBranches details{border-top:1px solid rgba(127,140,130,.16)}#vxBranches details:first-child{border-top:0}#vxBranches summary{list-style:none}#vxBranches summary::-webkit-details-marker{display:none}#vxBranches .vxa-row{border-top:0!important}
#vxBranches .d{padding:0 4px 14px;font-size:13px}#vxBranches dl{margin:0}#vxBranches dl div{display:flex;justify-content:space-between;gap:14px;padding:7px 0}#vxBranches dt{color:var(--mu,#8C948E);flex:none}#vxBranches dd{margin:0;font-weight:600;text-align:right;overflow-wrap:anywhere}
#vxBranches .vxa-act{margin-top:10px}#vxBranches .vxa-act a:only-child{grid-column:1/-1}#vxBranches input{margin-bottom:10px;font-size:16px}#vxBranches .s{color:var(--mu,#8C948E);font-size:13px;padding:14px 0}#aboutContact{margin:14px 0;font-size:13px;line-height:1.7;overflow-wrap:anywhere}`;
  document.head.appendChild(css);
  about.classList.add('vxa'); about.style.setProperty('padding', '18px', 'important');
  const ic = n => `<svg class="vi" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-${n}"/></svg>`, tel = v => String(v).replace(/[^\d+]/g, ''), uniq = l => l.filter((x, i) => x && l.indexOf(x) === i);
  const FIELDS = 'id, name, city, region, address, office_type, phones, mobile, email, latitude, longitude, hours_weekdays, hours_saturday, hours_sunday, services, has_atm, has_parking, wheelchair';
  const head = n => `<div class="vxa-head"><div><b>Branches</b>${n ? `<small style="display:block">${n === 1 ? '1 branch' : n + ' branches'}</small>` : ''}</div><button type="button" data-map>Map view</button></div>`;
  // A branch without a saved place (Admin, Branches) is shown at its area, as named on the map of Addis Ababa, and is marked as approximate.
  const AREAS = { 'bole airport': [850, 890], 'haya ?hulet': [583, 438], '22 maz': [583, 438], bole: [720, 575], megenagna: [980, 380], kazanchis: [560, 470], mexico: [250, 620], piass: [230, 250], piazz: [230, 250], 'meskel': [360, 555], 'arat kilo': [520, 215], '4 kilo': [520, 215], lideta: [170, 575], yeka: [930, 210], kirkos: [450, 700], arada: [130, 180], entoto: [450, -10], gul: [20, 40], 'shiro meda': [330, -150],
    cmc: [1180, 160], ayat: [1500, 300], gerji: [950, 460], summit: [1300, 480], sarbet: [150, 850], kera: [380, 900], saris: [600, 1100], kality: [420, 1350], 'old airport': [-80, 780], torhailoch: [-240, 520], kolfe: [-330, 230] };
  // The middle of the larger cities, for a branch there without a saved place.
  const CITIES = { adama: [8.541, 39.269], nazret: [8.541, 39.269], hawassa: [7.05, 38.476], awassa: [7.05, 38.476], 'bahir ?dar': [11.594, 37.391], mekel: [13.497, 39.475], 'dire ?dawa': [9.601, 41.854], jimma: [7.674, 36.834], 'gond[ae]r': [12.603, 37.467], dess: [11.133, 39.633], 'jig?jiga': [9.35, 42.8], bishoftu: [8.75, 38.983], 'debre ?z': [8.75, 38.983], 'debre ?bir': [9.68, 39.533], 'debre ?mar': [10.35, 37.733], shas: [7.2, 38.6], asel: [7.95, 39.133], harar: [9.312, 42.124], 'arba ?m': [6.033, 37.55], nekem: [9.083, 36.55], ambo: [8.983, 37.85], sebeta: [8.917, 38.617], burayu: [9.083, 38.667], sululta: [9.183, 38.75], soddo: [6.86, 37.76], hosa: [7.55, 37.85], dilla: [6.41, 38.31], gambel: [8.25, 34.583], assosa: [10.067, 34.533], semera: [11.792, 41.005] };
  const inside = (a, g) => a >= 3 && a <= 15 && g >= 33 && g <= 48;
  const spot = b => {
    // A place outside Ethiopia is a typing mistake. The two numbers the wrong way round are put right.
    if (b.latitude !== null && b.longitude !== null) { const a = Number(b.latitude), g = Number(b.longitude); if (inside(a, g)) return { lat: a, lng: g }; if (inside(g, a)) return { lat: g, lng: a }; }
    if (![b.city, b.region].some(t => /addis|^a\.?a\.?$/i.test((t || '').trim()))) {
      const c = Object.keys(CITIES).find(k => [b.city, b.name, b.address].some(t => new RegExp('\\b' + k, 'i').test(t || ''))); return c ? { lat: CITIES[c][0], lng: CITIES[c][1], near: true } : null;
    }
    const find = s => { const t = String(s || '').replace(/^\s*22\b/, 'haya hulet'); return AREA(t); }, AREA = t => Object.keys(AREAS).find(k => new RegExp('\\b' + k, 'i').test(t || '')), k = find(b.address) || find(b.name), [x, y] = AREAS[k] || AREAS.meskel;
    return { lat: 9.055 - y / 11100, lng: 38.73 + x / 11000, near: true };
  };
  const search = b => window.open('https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent(uniq([b.name, b.address, b.city, 'Ethiopia']).join(', ')), '_blank', 'noopener');

  function card(b, mine) {
    const phones = uniq([b.mobile, ...(b.phones || [])]);
    const rows = [['Weekdays', b.hours_weekdays], ['Saturday', b.hours_saturday], ['Sunday', b.hours_sunday], ['Phone', phones.join(', ')], ['Email', b.email], ['Services', (b.services || []).join(', ')], ['Also here', [b.has_atm && 'ATM', b.has_parking && 'Parking', b.wheelchair && 'Wheelchair access'].filter(Boolean).join(', ')]].filter(r => r[1]);
    return `<details><summary class="vxa-row"><i>${ic('bank')}</i><span><strong>${esc(b.name)}</strong><small>${mine ? 'My branch · ' : ''}${esc(uniq([b.address, b.city, b.region]).join(', '))}</small></span><em aria-hidden="true">›</em></summary><div class="d">
      ${rows.length ? `<dl>${rows.map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>` : '<div class="s">No phone number or opening hours recorded yet.</div>'}
      <div class="vxa-act">${phones.length ? `<a href="tel:${esc(tel(phones[0]))}">Call</a>` : ''}<a href="#" data-pin="${esc(b.id)}">On the map</a></div></div></details>`;
  }
  let list = null, own = null;
  async function load() {
    const sb = window.vxApp.sb(), [l, m] = await Promise.all([sb.from('branches').select(FIELDS).eq('is_active', true).order('name'), sb.from('members').select('branch_id').maybeSingle()]);
    if (l.error) throw l.error;
    own = m.data?.branch_id; appState.member.branchId = own;
    list = l.data.sort((a, b) => (b.id === own) - (a.id === own) || (b.office_type === 'Head Office') - (a.office_type === 'Head Office'));
    Object.keys(VERTEX_BRANCH_COORDINATES).forEach(k => delete VERTEX_BRANCH_COORDINATES[k]);
    list.forEach(b => { const s = spot(b); if (s) VERTEX_BRANCH_COORDINATES[b.id] = { ...s, name: b.name, short: b.name.replace(/\s*branch$/i, ''), place: uniq([b.address, b.city]).join(', ') + (s.near ? ' · Approximate place' : '') }; });
  }
  async function show() {
    if (!wrap.children.length) wrap.innerHTML = head() + '<div class="s">Loading</div>';
    wrap.id = 'vxBranches';
    try {
      await load();
      wrap.innerHTML = head(list.length) + (list.length > 6 ? '<input class="vxs-in" type="search" aria-label="Find a branch" placeholder="Find a branch or city">' : '') + '<div class="vxa-list"></div>';
      const draw = q => { const f = list.filter(b => [b.name, b.city, b.region, b.address].join(' ').toLowerCase().includes(q)); wrap.querySelector('.vxa-list').innerHTML = f.map(b => card(b, b.id === own)).join('') || `<div class="s">${q ? 'No branch matches.' : 'No branch is open at the moment.'}</div>`; };
      draw(''); const i = wrap.querySelector('input'); if (i) i.oninput = () => draw(i.value.trim().toLowerCase());
    } catch (_) { wrap.innerHTML = head() + '<div class="s" role="alert">The branches could not be loaded. Check your internet.</div><div class="vxa-act"><a href="#" data-again>Try again</a></div>'; }
  }
  wrap.addEventListener('click', e => {
    const pin = e.target.closest('[data-pin]'), map = e.target.closest('[data-map]'), again = e.target.closest('[data-again]');
    if (!pin && !map && !again) return; e.preventDefault();
    if (again) { wrap.innerHTML = ''; show(); } else openBranchMap(pin?.dataset.pin);
  });
  // The map asks for the branches when it opens before the About page did.
  const openMap = window.openBranchMap;
  window.openBranchMap = async k => { try {
    if (!list) await load(); const b = list.find(x => x.id === k) || list[0];
    if (!b) return showToast('No branch is open at the moment');
    // A branch in a town that is not known here opens in Google Maps.
    if (k ? !VERTEX_BRANCH_COORDINATES[b.id] : !Object.keys(VERTEX_BRANCH_COORDINATES).length) return search(b);
    openMap(k || own);
  } catch (e) { showToast(window.vxApp.words(e)); } };

  async function contacts() {
    const r = await window.vxApp.sb().rpc('org_contact'), o = r.data || {}, st = window.vxApp.settings(), phone = (o.phones || [])[0];
    const place = uniq([o.subtown, o.city, o.region, o.pobox && 'P.O. Box ' + o.pobox]).join(', ');
    const cells = [[list?.length, 'Branches'], [st && window.vxApp.etb(st.share_price, 0), 'One share'], [st && st.min_shares, 'Shares to start'], [st && Number(st.monthly) && window.vxApp.etb(st.monthly, 0), 'Monthly saving']].filter(c => c[0]);
    about.innerHTML = `<h4>${esc(o.name || 'Vertex SACCO')}</h4><small>${esc(o.slogan || '')}</small><div class="vxa-grid">${cells.map(([v, l]) => `<div><b>${esc(v)}</b><small>${l}</small></div>`).join('')}</div>
      ${(o.phones || []).length > 1 || place || o.email ? `<div id="aboutContact">${[(o.phones || []).join(', '), o.email, place].filter(Boolean).map(esc).join('<br>')}</div>` : ''}
      ${phone || o.email ? `<div class="vxa-act">${phone ? `<a href="tel:${esc(tel(phone))}">Call ${esc(phone)}</a>` : ''}${o.email ? `<a href="mailto:${esc(o.email)}">Email</a>` : ''}</div>` : ''}`;
  }
  const base = window.switchProfileTab;
  window.switchProfileTab = async t => { base(t); if (t === 'about') { await show(); contacts().catch(() => { }); } };
})();
