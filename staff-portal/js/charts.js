// Pie, ring, ranked bars, split bars and a line with area for the overview pages. Colours are fixed per name and were checked
// for colour blindness; every figure is also written as text. Load after admin-suite.js and before live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc } = K, num = n => Number(n || 0).toLocaleString('en-US');
  const css = document.createElement('style');
  css.textContent = `:root{--vc1:#0B7F5F;--vc2:#D9730D;--vc3:#2A78D6;--vc4:#EDA100;--vc5:#4A3AA7;--vc6:#E87BA4;--vc0:#8FA09D}
    .vc-round{display:flex;align-items:center;gap:22px;flex-wrap:wrap}.vc-round svg{flex:none;width:176px;height:176px;margin:0 auto;overflow:visible}.vc-round path,.vc-round circle{stroke:#fff;stroke-width:2;transition:opacity .15s}.vc-round text{text-anchor:middle;fill:var(--ink);font-family:inherit;font-variant-numeric:tabular-nums}
    .vc-round.on [data-k]:not(.hit){opacity:.35}.vc-keys{flex:1 1 210px;min-width:0;max-width:520px;margin:0;padding:0;list-style:none;font-size:13px}.vc-keys li{display:grid;grid-template-columns:12px minmax(0,1fr) auto 36px;gap:8px;align-items:center;padding:7px 0;border-top:1px solid rgba(21,79,75,.1);transition:opacity .15s}.vc-keys li:first-child{border-top:0}
    .vc-keys i,.vc-legend i{width:11px;height:11px;border-radius:3px;display:inline-block}.vc-keys b,.vc-rows b{font-variant-numeric:tabular-nums;text-align:right;white-space:nowrap}.vc-keys em{font-style:normal;color:var(--mut);text-align:right;font-variant-numeric:tabular-nums}.vc-keys small{display:block;color:var(--mut)}.vc-keys span,.vc-rows span{overflow-wrap:anywhere}
    .vc-rows{display:grid;gap:12px;font-size:13px}.vc-row{display:grid;grid-template-columns:minmax(90px,30%) minmax(0,1fr) minmax(64px,auto);gap:12px;align-items:center}.vc-track{height:16px;display:flex;gap:2px;border-radius:4px;background:rgba(21,79,75,.07)}.vc-track i{height:100%;min-width:2px}.vc-track i:last-child{border-radius:0 4px 4px 0}.vc-row:hover .vc-track{background:rgba(21,79,75,.13)}
    .vc-legend{display:flex;flex-wrap:wrap;gap:6px 16px;margin-bottom:12px;font-size:12px}.vc-legend i{margin-right:6px}
    .vc-line{position:relative;height:180px;background:linear-gradient(rgba(21,79,75,.1) 1px,transparent 1px) 0 0/100% 90px repeat-y;border-bottom:1px solid rgba(21,79,75,.2)}.vc-line svg{position:absolute;inset:0;width:100%;height:100%;overflow:visible}.vc-cols{position:absolute;inset:0;display:flex}.vc-cols>div{flex:1;position:relative;outline:0;border-radius:4px}.vc-cols>div:is(:hover,:focus-visible){background:rgba(21,79,75,.06)}.vc-cols u{position:absolute;left:50%;width:10px;height:10px;margin:0 0 -5px -5px;border-radius:50%;background:var(--vc1);box-shadow:0 0 0 2px #fff;opacity:0}.vc-cols>div:is(:hover,:focus-visible,:last-child) u{opacity:1}
    .vc-x{display:flex;font-size:11px;color:var(--mut);margin-top:6px;text-align:center}.vc-x span{flex:1;min-width:0}
    .vc-tip{position:fixed;z-index:100000;pointer-events:none;background:#0C3433;color:#fff;font-size:12px;line-height:1.5;padding:7px 10px;border-radius:8px;white-space:pre;max-width:92vw}.vc-tip[hidden]{display:none}
    .vc-top{margin-bottom:18px}@media(max-width:520px){.vc-row{grid-template-columns:minmax(0,1fr) auto}.vc-row .vc-track{grid-column:1/-1;grid-row:2}}@media print{.vc-round *,.vc-track,.vc-track i{-webkit-print-color-adjust:exact;print-color-adjust:exact}}`;
  document.head.appendChild(css);
  const none = t => `<p class="as-empty">${esc(t || 'Nothing recorded yet.')}</p>`;
  const share = (v, all) => { const p = v / all * 100; return p > 0 && p < 1 ? '<1%' : p > 99 && p < 100 ? '>99%' : Math.round(p) + '%'; };
  const short = v => v >= 1e9 ? +(v / 1e9).toFixed(1) + 'B' : v >= 1e6 ? +(v / 1e6).toFixed(1) + 'M' : v >= 1e4 ? +(v / 1e3).toFixed(1) + 'K' : num(Math.round(v));

  // A name keeps its colour for as long as the page is open, also after another branch is chosen.
  const colours = {};
  function colour(group, name, taken) {
    const g = colours[group] = colours[group] || {};
    if (!g[name] || taken.has(g[name])) g[name] = [1, 2, 3, 4, 5, 6].find(n => !taken.has(n) && !Object.values(g).includes(n)) || [1, 2, 3, 4, 5, 6].find(n => !taken.has(n)) || 0;
    taken.add(g[name]); return g[name];
  }
  const slice = (a, b, r, hole) => {
    const p = (x, q) => `${(q * Math.sin(x * 2 * Math.PI)).toFixed(2)} ${(-q * Math.cos(x * 2 * Math.PI)).toFixed(2)}`, big = b - a > .5 ? 1 : 0;
    return hole ? `M${p(a, r)}A${r} ${r} 0 ${big} 1 ${p(b, r)}L${p(b, hole)}A${hole} ${hole} 0 ${big} 0 ${p(a, hole)}Z` : `M0 0L${p(a, r)}A${r} ${r} 0 ${big} 1 ${p(b, r)}Z`;
  };
  // items: { name, value, note?, c? (fixed colour 1 to 6) }. group: names in the same group share their colours. pie: without a hole.
  function round(items, { group = '', fmt = num, unit = '', pie = false, empty } = {}) {
    let list = items.map(x => ({ ...x, value: Math.max(0, Number(x.value) || 0) })).filter(x => x.value > 0);
    const all = list.reduce((t, x) => t + x.value, 0); if (!all) return none(empty);
    if (!list.every(x => x.c)) list.sort((a, b) => b.value - a.value);
    if (list.length > 6) { const rest = list.slice(5); list = [...list.slice(0, 5), { name: `Other (${rest.length})`, value: rest.reduce((t, x) => t + x.value, 0), c: '0' }]; }
    const taken = new Set(); let at = 0;
    list.forEach(x => { x.k = x.c ?? colour(group, x.name, taken); });
    const hole = pie ? 0 : 56, tip = x => `${x.name}\n${fmt(x.value)}${unit ? ' ' + unit : ''}, ${share(x.value, all)}`;
    const parts = list.map((x, i) => {
      const a = at, b = at += x.value / all, attr = `data-k="${i}" data-tip="${esc(tip(x))}" fill="var(--vc${x.k})"`;
      return list.length === 1 ? pie ? `<circle r="86" ${attr}/>` : `<path fill-rule="evenodd" d="M0 -86A86 86 0 1 1 -.01 -86ZM0 -56A56 56 0 1 1 -.01 -56Z" ${attr}/>` : `<path d="${slice(a, b, 86, hole)}" ${attr}/>`;
    }).join('');
    return `<div class="vc-round"><svg viewBox="-88 -88 176 176" role="img" aria-label="${esc(list.map(x => tip(x).replace('\n', ': ')).join('. '))}">${parts}${pie ? '' : `<text y="4" font-size="24" font-weight="800">${short(all)}</text><text y="22" font-size="11" style="fill:var(--mut)">${esc(unit || 'in total')}</text>`}</svg>
      <ul class="vc-keys">${list.map((x, i) => `<li data-k="${i}"><i style="background:var(--vc${x.k})"></i><span>${esc(x.name)}${x.note ? `<small>${esc(x.note)}</small>` : ''}</span><b>${fmt(x.value).replace(/\.00$/, '')}</b><em>${share(x.value, all)}</em></li>`).join('')}</ul></div>`;
  }

  // Ranked bars in one colour: items { name, value, note? }, the largest first.
  function rank(items, { fmt = num, c = 1, max = 8, empty } = {}) {
    const list = items.map(x => ({ ...x, value: Number(x.value) || 0 })).filter(x => x.value > 0).sort((a, b) => b.value - a.value), top = list[0]?.value; if (!top) return none(empty);
    const more = list.slice(max), all = list.reduce((t, x) => t + x.value, 0);
    return `<div class="vc-rows">${list.slice(0, max).map(x => `<div class="vc-row" data-tip="${esc(`${x.name}\n${fmt(x.value)}, ${share(x.value, all)} of all`)}"><span>${esc(x.name)}</span><div class="vc-track"><i style="width:${x.value / top * 100}%;background:var(--vc${c})"></i></div><b>${fmt(x.value)}</b></div>`).join('')}</div>${more.length ? `<p class="as-foot">${num(more.length)} more: ${fmt(more.reduce((t, x) => t + x.value, 0))}</p>` : ''}`;
  }

  // Split bars: rows { name, <key>: value }, series [{ key, name, c }]. full: every bar has the same length and shows shares.
  function split(rows, series, { fmt = num, full = false, max = 10, empty } = {}) {
    const list = rows.map(r => ({ ...r, all: series.reduce((t, s) => t + Math.max(0, Number(r[s.key]) || 0), 0) })).filter(r => r.all > 0).sort((a, b) => b.all - a.all), top = list[0]?.all; if (!top) return none(empty);
    return `<div class="vc-legend">${series.map(s => `<span><i style="background:var(--vc${s.c})"></i>${esc(s.name)}</span>`).join('')}</div><div class="vc-rows">${list.slice(0, max).map(r => `<div class="vc-row"><span>${esc(r.name)}</span><div class="vc-track" style="${full ? '' : `width:${r.all / top * 100}%`}">${series.filter(s => Number(r[s.key]) > 0).map(s => `<i data-tip="${esc(`${r.name}, ${s.name}\n${fmt(r[s.key])}, ${share(Number(r[s.key]), r.all)}`)}" style="flex:${Number(r[s.key]) / r.all} 1 0;background:var(--vc${s.c})"></i>`).join('')}</div><b>${fmt(r.all)}</b></div>`).join('')}</div>${list.length > max ? `<p class="as-foot">The ${max} largest of ${num(list.length)} are shown.</p>` : ''}
      <details class="ld-data" style="margin-top:14px"><summary>Show as table</summary><div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Name</th>${series.map(s => `<th class="ld-r">${esc(s.name)}</th>`).join('')}</tr></thead><tbody>${list.map(r => `<tr><td>${esc(r.name)}</td>${series.map(s => `<td class="ld-r">${fmt(r[s.key])}</td>`).join('')}</tr>`).join('')}</tbody></table></div></details>`;
  }

  // One line with a light area: points { label, short, value }.
  function line(points, { name, fmt = num, empty } = {}) {
    const raw = Math.max(0, ...points.map(p => Number(p.value))); if (!raw) return none(empty);
    const step = 10 ** Math.floor(Math.log10(raw)), top = [1, 2, 4, 5, 10].map(k => k * step).find(v => v >= raw && (v >= 2 || fmt !== num)) || Math.max(2, 10 * step), n = points.length;
    const xy = points.map((p, i) => `${((i + .5) / n * 100).toFixed(2)} ${(100 - p.value / top * 100).toFixed(2)}`), path = 'M' + xy.join('L');
    return `<div class="ld-chart"><div class="ld-axis"><span>${short(top)}</span><span>${short(top / 2)}</span><span>0</span></div><div><div class="vc-line"><svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true"><path d="${path}L${((n - .5) / n * 100).toFixed(2)} 100L${(50 / n).toFixed(2)} 100Z" fill="var(--vc1)" opacity=".1"/><path d="${path}" fill="none" stroke="var(--vc1)" stroke-width="2" stroke-linejoin="round" vector-effect="non-scaling-stroke"/></svg>
      <div class="vc-cols">${points.map(p => `<div tabindex="0" role="img" aria-label="${esc(`${p.label}, ${name}: ${fmt(p.value)}`)}" data-tip="${esc(`${p.label}\n${name}: ${fmt(p.value)}`)}"><u style="bottom:${p.value / top * 100}%"></u></div>`).join('')}</div></div><div class="vc-x">${points.map(p => `<span>${esc(p.short)}</span>`).join('')}</div></div></div>
      <details class="ld-data" style="margin-top:14px"><summary>Show as table</summary><div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Period</th><th class="ld-r">${esc(name)}</th></tr></thead><tbody>${points.map(p => `<tr><td>${esc(p.label)}</td><td class="ld-r">${fmt(p.value)}</td></tr>`).join('')}</tbody></table></div></details>`;
  }

  /* ---------- the small window with the figure ---------- */
  const tip = document.createElement('div'); tip.className = 'vc-tip'; tip.hidden = true; tip.setAttribute('aria-hidden', 'true'); document.body.appendChild(tip);
  const mark = el => {
    document.querySelectorAll('.vc-round.on').forEach(r => { r.classList.remove('on'); r.querySelectorAll('.hit').forEach(x => x.classList.remove('hit')); });
    const r = el?.closest?.('[data-k]')?.closest('.vc-round'); if (r) { r.classList.add('on'); r.querySelectorAll(`[data-k="${el.closest('[data-k]').dataset.k}"]`).forEach(x => x.classList.add('hit')); }
  };
  const place = (x, y) => { const w = tip.offsetWidth, h = tip.offsetHeight; tip.style.left = Math.max(6, Math.min(innerWidth - w - 6, x - w / 2)) + 'px'; tip.style.top = (y - h - 14 < 6 ? y + 18 : y - h - 14) + 'px'; };
  const show = (el, x, y) => {
    const t = el?.closest?.('[data-tip]'); mark(el); tip.hidden = !t; if (!t) return;
    // A dialog lies above everything else, so the figure moves into it.
    const home = t.closest('dialog') || document.body; if (tip.parentNode !== home) home.appendChild(tip);
    tip.textContent = t.dataset.tip; place(x, y);
  };
  document.addEventListener('pointermove', e => { if (!tip.hidden || e.target.closest?.('[data-tip],[data-k],.vc-round')) show(e.target, e.clientX, e.clientY); });
  // A tap on a phone.
  document.addEventListener('pointerdown', e => show(e.target, e.clientX, e.clientY));
  document.addEventListener('focusin', e => { const t = e.target.closest?.('.vc-cols [data-tip]'); if (t && t.matches(':focus-visible')) { const b = t.getBoundingClientRect(); show(t, b.left + b.width / 2, b.top + 20); } });
  document.addEventListener('focusout', () => { tip.hidden = true; });
  document.addEventListener('scroll', () => { tip.hidden = true; }, true);

  Object.assign(K, { round, rank, split, line });
})();
