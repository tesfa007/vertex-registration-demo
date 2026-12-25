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
  const head = map => `<div class="vxa-head"><div><b>Branches</b></div>${map ? '<button type="button" data-map>Map view</button>' : ''}</div>`;

  function card(b, mine) {
    const phones = uniq([b.mobile, ...(b.phones || [])]), map = b.latitude !== null && b.longitude !== null;
    const rows = [['Weekdays', b.hours_weekdays], ['Saturday', b.hours_saturday], ['Sunday', b.hours_sunday], ['Phone', phones.join(', ')], ['Email', b.email], ['Services', (b.services || []).join(', ')], ['Also here', [b.has_atm && 'ATM', b.has_parking && 'Parking', b.wheelchair && 'Wheelchair access'].filter(Boolean).join(', ')]].filter(r => r[1]);
    return `<details><summary class="vxa-row"><i>${ic('bank')}</i><span><strong>${esc(b.name)}</strong><small>${mine ? 'My branch · ' : ''}${esc(uniq([b.address, b.city, b.region]).join(', '))}</small></span><em aria-hidden="true">›</em></summary><div class="d">
      ${rows.length ? `<dl>${rows.map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>` : '<div class="s">No phone number or opening hours recorded yet.</div>'}
      ${phones.length || map ? `<div class="vxa-act">${phones.length ? `<a href="tel:${esc(tel(phones[0]))}">Call</a>` : ''}${map ? `<a href="#" data-pin="${esc(b.id)}">On the map</a>` : ''}</div>` : ''}</div></details>`;
  }
  let list = null, own = null;
  async function load() {
    const sb = window.vxApp.sb(), [l, m] = await Promise.all([sb.from('branches').select(FIELDS).eq('is_active', true).order('name'), sb.from('members').select('branch_id').maybeSingle()]);
    if (l.error) throw l.error;
    own = m.data?.branch_id; appState.member.branchId = own;
    list = l.data.sort((a, b) => (b.id === own) - (a.id === own) || (b.office_type === 'Head Office') - (a.office_type === 'Head Office'));
    Object.keys(VERTEX_BRANCH_COORDINATES).forEach(k => delete VERTEX_BRANCH_COORDINATES[k]);
    list.filter(b => b.latitude !== null && b.longitude !== null).forEach(b => { VERTEX_BRANCH_COORDINATES[b.id] = { lat: Number(b.latitude), lng: Number(b.longitude), name: b.name, short: b.name.replace(/\s*branch$/i, ''), place: uniq([b.address, b.city]).join(', ') }; });
  }
  async function show() {
    if (!wrap.children.length) wrap.innerHTML = head() + '<div class="s">Loading</div>';
    wrap.id = 'vxBranches';
    try {
      await load();
      wrap.innerHTML = head(Object.keys(VERTEX_BRANCH_COORDINATES).length) + (list.length > 6 ? '<input class="vxs-in" type="search" aria-label="Find a branch" placeholder="Find a branch or city">' : '') + '<div class="vxa-list"></div>';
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
  window.openBranchMap = async k => { try { if (!list) await load(); openMap(k || own); } catch (e) { showToast(window.vxApp.words(e)); } };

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
