// Profile > About: the active branches from the database. Load after customer-messages.js.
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
  const base = window.switchProfileTab;
  window.switchProfileTab = t => { base(t); if (t === 'about') show(); };
})();
