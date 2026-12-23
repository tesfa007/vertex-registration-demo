// Profile > About: contact details from Organization settings and the active branches. Load after customer-messages.js.
(function () {
  'use strict';
  const root = document.getElementById('vxBranches');
  if (!root) return;
  const css = document.createElement('style');
  css.textContent = `#vxBranches details{background:#fff;border:.5px solid rgba(21,79,75,.14);border-radius:16px;margin-bottom:8px;color:#0A1C1A;font-size:12px}#vxBranches summary{list-style:none;cursor:pointer;padding:12px 14px;min-height:44px;box-sizing:border-box}#vxBranches summary::-webkit-details-marker{display:none}
#vxBranches .n{display:flex;justify-content:space-between;gap:8px;align-items:center;font-weight:700;font-size:13px;overflow-wrap:anywhere}#vxBranches .s{color:#5F7A77;margin-top:3px;line-height:1.45;overflow-wrap:anywhere}#vxBranches dl{margin:0;padding:0 14px}#vxBranches dl div{display:flex;justify-content:space-between;gap:12px;padding:6px 0;border-top:1px solid rgba(21,79,75,.08)}#vxBranches dt{color:#5F7A77;flex:none}#vxBranches dd{margin:0;font-weight:600;text-align:right;overflow-wrap:anywhere}
#vxBranches .go{display:flex;flex-wrap:wrap;gap:8px;padding:10px 14px 14px}#vxBranches .go a{flex:1;min-width:120px;text-align:center;padding:12px 10px;border-radius:99px;background:#154F4B;color:#fff;font-weight:700;text-decoration:none}#vxBranches .go a.alt{background:#EBF4F2;color:#154F4B}#vxBranches input{width:100%;box-sizing:border-box;margin-bottom:10px;font-size:16px}`;
  document.head.appendChild(css);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const tel = v => String(v).replace(/[^\d+]/g, '');
  const FIELDS = 'id, name, city, region, address, office_type, phones, mobile, email, latitude, longitude, hours_weekdays, hours_saturday, hours_sunday, services, has_atm, has_parking, wheelchair';

  function card(b, mine) {
    const place = [b.address, b.city, b.region].filter((x, i, l) => x && l.indexOf(x) === i).join(', ');
    const phones = [...new Set([b.mobile, ...(b.phones || [])].filter(Boolean))], map = b.latitude !== null && b.longitude !== null;
    const extras = [b.has_atm && 'ATM', b.has_parking && 'Parking', b.wheelchair && 'Wheelchair access'].filter(Boolean).join(', ');
    const rows = [['Weekdays', b.hours_weekdays], ['Saturday', b.hours_saturday], ['Sunday', b.hours_sunday], ['Phone', phones.join(', ')], ['Email', b.email], ['Services', (b.services || []).join(', ')], ['Also here', extras]].filter(r => r[1]);
    return `<details ${mine ? 'open' : ''}><summary><div class="n"><span>${esc(b.name)}</span>${mine ? '<span class="vx-tag ok">My branch</span>' : b.office_type === 'Head Office' ? '<span class="vx-tag">Head Office</span>' : ''}</div><div class="s">${esc(place)}</div></summary>
      ${rows.length ? `<dl>${rows.map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>` : '<div class="s" style="padding:0 14px 12px">No phone number or opening hours recorded yet.</div>'}
      ${phones.length || map ? `<div class="go">${phones.length ? `<a href="tel:${esc(tel(phones[0]))}">Call</a>` : ''}${map ? `<a class="alt" target="_blank" rel="noopener" href="https://www.google.com/maps?q=${Number(b.latitude)},${Number(b.longitude)}">Open map</a>` : ''}</div>` : ''}</details>`;
  }
  async function show() {
    const head = '<div class="branch-section-header"><span class="sacco-section-title" style="font-size:13px">Branches</span></div>';
    if (!root.children.length) root.innerHTML = head + '<p class="s">Loading</p>';
    try {
      const sb = window.vertexSupabase;
      const [l, m] = await Promise.all([sb.from('branches').select(FIELDS).eq('is_active', true).order('name'), sb.from('members').select('branch_id').maybeSingle()]);
      if (l.error) throw l.error;
      const own = m.data?.branch_id, list = l.data.sort((a, b) => (b.id === own) - (a.id === own) || (b.office_type === 'Head Office') - (a.office_type === 'Head Office'));
      root.innerHTML = head + (list.length > 6 ? '<input class="video-input-field" type="search" aria-label="Find a branch" placeholder="Find a branch or city">' : '') + '<div data-l></div>';
      const draw = q => { const f = list.filter(b => [b.name, b.city, b.region, b.address].join(' ').toLowerCase().includes(q)); root.querySelector('[data-l]').innerHTML = f.map(b => card(b, b.id === own)).join('') || `<p class="s">${q ? 'No branch matches.' : 'No branch is open at the moment.'}</p>`; };
      draw(''); const i = root.querySelector('input'); if (i) i.oninput = () => draw(i.value.trim().toLowerCase());
    } catch (_) {
      root.innerHTML = head + '<p class="s" role="alert">The branches could not be loaded. Check your internet.</p><div class="go"><a href="#" class="alt">Try again</a></div>';
      root.querySelector('a').onclick = e => { e.preventDefault(); root.innerHTML = ''; show(); };
    }
  }
  // Shown, marked as a sample and without a link, until Organization settings has the real ones.
  const SAMPLE = { phone: '8841', email: 'support@vertexsacco.et' };
  const ICON = { Phone: '<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"/>',
    Email: '<path d="M4 4h16c1.1 0 2 .9 2 2v12c0 1.1-.9 2-2 2H4c-1.1 0-2-.9-2-2V6c0-1.1.9-2 2-2z"/><polyline points="22,6 12,13 2,6"/>', Address: '<path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z"/><circle cx="12" cy="10" r="3"/>' };
  async function contacts() {
    const box = document.getElementById('aboutContacts'), r = await window.vertexSupabase.rpc('org_contact');
    if (r.error || !r.data) return;
    const o = r.data, slogan = document.getElementById('aboutSlogan');
    document.getElementById('aboutName').textContent = o.name; slogan.textContent = o.slogan || ''; slogan.hidden = !o.slogan;
    const row = (label, v, href) => `<${href ? `a href="${esc(href)}"` : 'div'} class="about-contact-row"><div class="about-contact-icon"><svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4">${ICON[label.split(' ')[0]]}</svg></div><div class="about-contact-info"><span class="about-contact-label">${label}</span><span class="about-contact-val" style="overflow-wrap:anywhere">${esc(v)}</span></div>${href ? '<span class="about-contact-arrow">↗</span>' : ''}</${href ? 'a' : 'div'}>`;
    const place = [o.subtown, o.city, o.region, o.pobox && 'P.O. Box ' + o.pobox].filter((x, i, l) => x && l.indexOf(x) === i).join(', ');
    box.innerHTML = (o.phones?.length ? o.phones.map(p => row('Phone', p, 'tel:' + tel(p))).join('') : row('Phone (sample)', SAMPLE.phone))
      + (o.email ? row('Email', o.email, 'mailto:' + o.email) : row('Email (sample)', SAMPLE.email)) + (place ? row('Address', place) : '');
  }
  const base = window.switchProfileTab;
  window.switchProfileTab = t => { base(t); if (t === 'about') { contacts(); show(); } };
})();
