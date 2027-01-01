// Loan > Collection List: which loan payments are late, due today, in the next 7 days and this month, per officer, with phone numbers.
// The database counts every amount (payments_to_collect) and gives loans to an officer (set_loan_officer). Load after live-data.js, loans-live.js and member-profile.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.tiles || !document.getElementById('loanPaneCollect')) return;
  const { esc, rpc, say, dialog, pill, opts } = K;
  if (typeof LOAN_PANES === 'object') LOAN_PANES.collect = 'loanPaneCollect';
  const css = document.createElement('style');
  css.textContent = `.cl-picks{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(150px,100%),1fr));gap:10px;margin-bottom:16px}.cl-picks button{all:unset;box-sizing:border-box;cursor:pointer;padding:14px 16px;border-radius:14px;background:#fff;border:1px solid rgba(21,79,75,.18)}.cl-picks button:hover{border-color:var(--pri)}.cl-picks button:focus-visible{outline:2px solid var(--acc);outline-offset:2px}.cl-picks button[aria-pressed=true]{background:var(--pri);border-color:var(--pri);color:#fff}
    .cl-picks span{display:block;font-size:12.5px;font-weight:600;color:var(--mut)}.cl-picks b{display:block;font-size:22px;margin:3px 0}.cl-picks small{font-size:12.5px;color:var(--mut)}.cl-picks [aria-pressed=true] span,.cl-picks [aria-pressed=true] small{color:#fff}.cl-table td{vertical-align:top}.cl-table a{color:var(--pri);font-weight:600;white-space:nowrap}
    @media(max-width:560px){.cl-picks{grid-template-columns:1fr 1fr}.cl-picks b{font-size:19px}}`;
  document.head.appendChild(css);
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const plus = (d, n) => new Date(Date.parse(d) + n * 864e5).toISOString().slice(0, 10);
  const st = { when: 'today', officer: '', branch: '', q: '' }; let D = null, page = null;

  // A late loan counts with all that is due. A later payment counts with that payment only.
  const KINDS = {
    late: ['Late', r => r.late > 0, r => r.due],
    today: ['Today', r => r.next === D.today, r => r.late > 0 ? r.amount : Number(r.due) || r.amount],
    week: ['Next 7 days', r => r.next && r.next <= plus(D.today, 6), r => r.amount],
    month: ['This month', r => r.next && r.next.slice(0, 7) === D.today.slice(0, 7), r => r.amount]
  };
  const mine = r => !st.officer || (st.officer === 'none' ? !r.officer_id : r.officer_id === (st.officer === 'me' ? D.me : st.officer));
  const sum = (l, f) => l.reduce((s, r) => s + Number(f(r) || 0), 0);
  const list = () => { const [, has, amount] = KINDS[st.when], q = st.q.trim().toLowerCase(); return D.rows.filter(r => mine(r) && has(r) && (!q || [r.member, r.member_no, r.number, r.phone].some(x => String(x || '').toLowerCase().includes(q)))).map(r => ({ ...r, pay: Number(amount(r) || 0) })).sort((a, b) => st.when === 'late' ? b.late - a.late : String(a.next).localeCompare(String(b.next)) || a.member.localeCompare(b.member)); };
  const state = r => r.late > 0 ? pill(`${r.late} day${r.late === 1 ? '' : 's'} late`, 'bad') : pill('On time', 'ok');
  const title = () => `${KINDS[st.when][0]}, ${st.officer === 'me' ? 'my loans' : st.officer === 'none' ? 'loans without an officer' : st.officer ? D.rows.find(r => r.officer_id === st.officer)?.officer || '' : 'all officers'}`;

  function draw() {
    const l = list(), give = l.some(r => r.give), many = new Set(D.rows.map(r => r.branch_id)).size > 1, people = [...new Map(D.rows.filter(r => r.officer_id).map(r => [r.officer_id, r.officer])).entries()].filter(([i]) => i !== D.me).sort((a, b) => a[1].localeCompare(b[1]));
    page.querySelector('[data-tiles]').innerHTML = Object.entries(KINDS).map(([k, [name, has, amount]]) => { const x = D.rows.filter(r => mine(r) && has(r)); return `<button type="button" data-when="${k}" aria-pressed="${k === st.when}"><span>${name}</span><b>${x.length}</b><small>ETB ${money(sum(x, amount))}</small></button>`; }).join('');
    const o = page.querySelector('[name=officer]'); o.innerHTML = opts([['', 'All officers'], ['me', 'My loans'], ...people, ['none', 'No officer yet']], st.officer);
    page.querySelector('[data-out]').innerHTML = l.length ? `<div class="as-table-wrap"><table class="dash-table cl-table"><thead><tr>${give ? '<th><input type="checkbox" data-all aria-label="Choose all"></th>' : ''}<th>Member</th><th>Phone</th><th>Loan</th><th>${st.when === 'late' ? 'Late' : 'Payment day'}</th><th class="ld-r">To collect (ETB)</th><th class="ld-r">Still owed (ETB)</th><th>Officer</th><th></th></tr></thead><tbody>${l.map(r => `<tr>${give ? `<td>${r.give ? `<input type="checkbox" data-pick="${esc(r.id)}" aria-label="Choose ${esc(r.member)}">` : ''}</td>` : ''}
      <td><button type="button" class="mp-link" data-member="${esc(r.member_id)}">${esc(r.member)}</button><div class="as-sub">${esc(r.member_no)}</div></td><td>${r.phone ? `<a href="tel:${esc(r.phone.replace(/[^+\d]/g, ''))}">${esc(r.phone)}</a>` : 'No phone'}</td><td>${esc(r.number)}<div class="as-sub">${esc(r.product)}${many ? ', ' + esc(r.branch) : ''}</div></td>
      <td>${st.when === 'late' ? '' : `<b>${day(r.next)}</b><br>`}${state(r)}${r.auto ? '<div class="as-sub">Taken from savings by itself</div>' : ''}</td><td class="ld-r"><b>${money(r.pay)}</b></td><td class="ld-r">${money(r.owed)}</td><td>${r.officer ? esc(r.officer) : '<span class="as-sub">Nobody</span>'}</td><td><button type="button" class="as-btn alt sm" data-vd-loan="${esc(r.id)}">Open loan</button></td></tr>`).join('')}</tbody><tfoot><tr>${give ? '<td></td>' : ''}<td colspan="4"><b>Total, ${l.length} payment${l.length === 1 ? '' : 's'}</b></td><td class="ld-r"><b>${money(sum(l, r => r.pay))}</b></td><td class="ld-r"><b>${money(sum(l, r => r.owed))}</b></td><td colspan="2"></td></tr></tfoot></table></div>`
      : `<p class="as-empty">${{ late: 'No loan is late.', today: 'No payment is due today.', week: 'No payment is due in the next 7 days.', month: 'No more payment is due this month.' }[st.when]}</p>`;
    page.querySelectorAll('[data-csv],[data-print]').forEach(b => { b.disabled = !l.length; }); picked();
  }
  const chosen = () => [...page.querySelectorAll('[data-pick]:checked')].map(c => c.dataset.pick);
  function picked() { const b = page.querySelector('[data-give]'), n = chosen().length; b.hidden = !n; b.textContent = `Give ${n} loan${n === 1 ? '' : 's'} to an officer`; }

  function give() {
    const ids = chosen(), rows = D.rows.filter(r => ids.includes(r.id)), b = new Set(rows.map(r => r.branch_id)); if (b.size > 1) return say('Choose loans of one branch', true);
    const staff = D.staff.filter(p => b.has(p.branch_id)); if (!staff.length) return say('This branch has no active staff', true);
    dialog('Give loans to an officer', `<p>${ids.length === 1 ? `Loan <b>${esc(rows[0].number)}</b> of <b>${esc(rows[0].member)}</b>.` : `<b>${ids.length}</b> loans, ETB ${money(sum(rows, r => r.owed))} still owed.`}</p><div class="as-form" style="margin-top:12px"><label class="full">Officer<select class="pay-input" name="officer" required>${opts(staff.map(p => [p.id, p.name]), '', 'Choose')}</select><small>This person looks after the payments and gets a message.</small></label></div>`, {
      save: 'Give loans', onSave: async (_, f) => { const n = await rpc('set_loan_officer', { p_loans: ids, p_officer: f.get('officer') }); say(`${n} loan${n === 1 ? '' : 's'} given`); D = await rpc('payments_to_collect', { p_branch: st.branch || null }); draw(); }
    });
  }
  const HEAD = ['Member', 'Member number', 'Phone', 'Loan', 'Product', 'Branch', 'Payment day', 'Days late', 'To collect (ETB)', 'Still owed (ETB)', 'Officer'];
  const csv = () => K.download('collection-list-' + st.when, HEAD, list().map(r => [r.member, r.member_no, r.phone, r.number, r.product, r.branch, st.when === 'late' ? '' : r.next, r.late, r.pay, r.owed, r.officer || '']));
  // A sheet for the officer on the road, with room for the amount and a signature.
  K.printSheet = (head, sub, cols, rows, foot) => {
    document.getElementById('vxSheet')?.remove(); const f = document.createElement('iframe'); f.id = 'vxSheet'; f.title = 'Printing'; f.style.cssText = 'position:fixed;width:0;height:0;border:0;right:0;bottom:0'; document.body.appendChild(f);
    const d = f.contentDocument, right = c => /ETB|^Late|^No\./.test(c) ? ' class="r"' : '';
    d.head.innerHTML = `<title>${esc(head)}</title><style>@page{size:A4 landscape;margin:12mm}body{font:11px/1.4 Arial,sans-serif;color:#111}h1{font-size:17px;margin:0;color:#154f4b}h2{font-size:13px;margin:16px 0 4px;color:#154f4b}p{margin:2px 0 10px}table{width:100%;border-collapse:collapse}th,td{border:1px solid #999;padding:5px 6px;text-align:left;vertical-align:top}th{background:#eef4f3}.r{text-align:right}tr{break-inside:avoid}</style>`;
    const table = (c, r, t) => `<table><thead><tr>${c.map(x => `<th${right(x)}>${esc(x)}</th>`).join('')}</tr></thead><tbody>${[...r, ...(t ? [t] : [])].map((x, i) => `<tr>${x.map((v, j) => `<td${right(c[j])}>${i === r.length ? `<b>${esc(v)}</b>` : esc(v)}</td>`).join('')}</tr>`).join('')}</tbody></table>`;
    d.body.innerHTML = `<h1>${esc(window.vxOrg?.name || 'Vertex')}</h1><p><b>${esc(head)}</b>. ${esc(sub)}</p>` + (Array.isArray(cols) ? table(cols, rows, foot) : cols.parts.map(p => `<h2>${esc(p.title)}</h2>${table(p.cols, p.rows, p.foot)}`).join(''));
    f.contentWindow.focus(); f.contentWindow.print();
  };
  const print = () => { const l = list(); K.printSheet('Collection list', `${title()}. ${day(D.today)}.`, ['No.', 'Member', 'Phone', 'Loan', 'Payment day', 'Late', 'To collect (ETB)', 'Paid (ETB)', 'Signature'], l.map((r, i) => [i + 1, r.member, r.phone || '', r.number, st.when === 'late' ? '' : day(r.next), r.late ? r.late + ' days' : '', money(r.pay), '', '']), ['', 'Total', '', '', '', '', money(sum(l, r => r.pay)), '', '']); };

  window.vxCollectionList = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : []; D = await rpc('payments_to_collect', { p_branch: st.branch || null });
    if (st.officer && !['me', 'none'].includes(st.officer) && !D.rows.some(r => r.officer_id === st.officer)) st.officer = '';
    page = document.createElement('div'); box.appendChild(page);
    page.innerHTML = `<div class="cl-picks" role="group" aria-label="Which payments" data-tiles></div><section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Payments to collect</h3><p class="dash-card-sub">The amounts hold what is due with interest and penalty. A payment in the future is an estimate until its day.</p></div></div>
      <div class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Officer<select class="pay-input" name="officer"></select></label><label class="ld-f grow">Search<input class="pay-input" name="q" type="search" placeholder="Name, phone or loan number" value="${esc(st.q)}"></label><button type="button" class="as-btn alt" data-print>Print</button><button type="button" class="as-btn alt" data-csv>Export CSV</button></div>
      <div class="as-row" style="margin-bottom:10px"><button type="button" class="as-btn sm" data-give hidden></button></div><div data-out aria-live="polite"></div></section>`;
    page.onclick = e => { const b = e.target.closest('button'); if (!b) return; if (b.dataset.when) { st.when = b.dataset.when; draw(); page.querySelector(`[data-when=${st.when}]`).focus(); } else if (b.dataset.member) window.vxMemberProfile(b.dataset.member, { tab: 'loans' }); else if ('give' in b.dataset) give(); else if ('csv' in b.dataset) csv(); else if ('print' in b.dataset) print(); };
    page.oninput = e => { if (e.target.name === 'q') { st.q = e.target.value; draw(); } };
    page.onchange = e => { const t = e.target; if (t.name === 'officer') { st.officer = t.value; draw(); } else if (t.name === 'branch') { st.branch = t.value; window.renderAllFinanceModules(); } else if ('all' in t.dataset) { page.querySelectorAll('[data-pick]').forEach(c => { c.checked = t.checked; }); picked(); } else if (t.dataset.pick) picked(); };
    draw();
  };
})();
