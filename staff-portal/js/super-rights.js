// Dashboard and Admin, Transactions: a Super Admin chooses between all rights open and the second-person rules.
// The choice is org_settings.super_admin_alone; the database checks it in second_person(). Load after backup.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, rpc, say, isSuper, applyOrg } = K;
  const RULES = [
    ['Members', 'Whoever registered a member or changed the details cannot approve that member.'],
    ['Accounts and shares', 'Whoever opened an account or entered shares cannot approve them.'],
    ['Money', 'Another person authorizes withdrawals, reversals, large deposits and transfer files.'],
    ['Loans', 'The committee gives its full number of votes. Whoever entered the application cannot vote on it. The General Manager approves next, and only Finance pays out.'],
    ['Instant credit', 'The branch manager approves first, large amounts also need the General Manager, and only Finance pays out. A Super Admin does not take these last steps.'],
    ['Write-offs, share changes, branch payments, closings, interest and dividends', 'Another person approves what one person prepared.'],
    ['Audit', 'Another person checks the paper tickets.'],
    ['Own member account', 'Another officer enters and approves everything on it.']
  ];
  const css = document.createElement('style');
  css.textContent = `.vx-rights .opt{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:10px;margin:14px 0 4px}.vx-rights .opt button{all:unset;box-sizing:border-box;cursor:pointer;padding:14px 16px;border-radius:12px;border:1.5px solid rgba(21,79,75,.2);background:#fff;color:var(--ink)}
    .vx-rights .opt button:hover{border-color:var(--pri)}.vx-rights .opt button:focus-visible{outline:2px solid var(--pri);outline-offset:2px}.vx-rights .opt button[aria-pressed=true]{border-color:var(--pri);background:#E9F6F0}.vx-rights .opt button:disabled{opacity:.6}
    .vx-rights .opt b{display:flex;justify-content:space-between;gap:8px;font-size:14px}.vx-rights .opt b em{font-style:normal;font-size:12px;color:#0B7A43}.vx-rights .opt small{display:block;margin-top:4px;font-size:12.5px;line-height:1.45;color:var(--mut)}
    .vx-rights details{margin-top:10px}.vx-rights summary{cursor:pointer;font-weight:600;font-size:13px}.vx-rules{margin:10px 0 0;padding:0;list-style:none;font-size:13px;line-height:1.5}.vx-rules li{padding:7px 0;border-top:1px solid rgba(21,79,75,.1)}.vx-rules b{display:block}`;
  document.head.appendChild(css);
  const list = `<ul class="vx-rules">${RULES.map(([t, d]) => `<li><b>${esc(t)}</b>${esc(d)}</li>`).join('')}</ul>`;

  function draw(box) {
    const open = !!window.vxOrg.super_admin_alone, b = (v, t, d) => `<button type="button" data-open="${v}" aria-pressed="${open === v}"><b>${t}${open === v ? '<em>In use now</em>' : ''}</b><small>${d}</small></button>`;
    box.innerHTML = `<h3 class="dash-card-title">Rights of the Super Admin</h3><p class="dash-card-sub">Choose how every Super Admin works. Other staff always need a second person.</p>
      <div class="opt" role="group" aria-label="Rights of the Super Admin">${b(true, 'All rights open', 'A Super Admin finishes every task alone. No second person is needed.')}${b(false, 'Apply the rules', 'A second person must approve what a Super Admin entered.')}</div>
      <details><summary>See the rules</summary>${list}</details>`;
    box.querySelectorAll('[data-open]').forEach(x => { x.onclick = () => choose(x.dataset.open === 'true'); });
  }
  async function choose(on) {
    if (on === !!window.vxOrg.super_admin_alone) return;
    const r = await K.sure(on ? 'Open all rights?' : 'Apply the rules?', on
      ? { yes: 'Yes, open all rights', text: 'Every Super Admin can then enter and approve the same task alone.' }
      : { yes: 'Yes, apply the rules', text: 'These rules then also apply to every Super Admin:', html: list });
    if (!r) return;
    try { await rpc('save_super_admin_alone', { p_on: on }); applyOrg(await rpc('org_profile')); } catch (x) { return say(x.message, true); }
    document.querySelectorAll('.vx-rights').forEach(draw);
    K.finished(on ? 'All rights are open' : 'The rules apply now', on ? 'A Super Admin needs no second person.' : 'A Super Admin needs a second person for their own work.');
  }
  const card = cls => { const n = document.createElement('section'); n.className = cls + ' vx-rights'; draw(n); return n; };
  const known = () => isSuper() && window.vxOrg && 'super_admin_alone' in window.vxOrg;
  window.vxSuperRights = el => { if (known()) { const n = card('as-card'); n.style.marginTop = '14px'; el.appendChild(n); } };
  // The dashboard asks for the backup note each time it is painted. This card goes above it.
  const note = window.vxBackupNote;
  window.vxBackupNote = async box => {
    await note?.(box);
    if (isSuper() && !window.vxOrg) { try { applyOrg(await rpc('org_profile')); } catch (_) { return; } }
    if (known() && box.isConnected && !box.querySelector('.vx-rights')) box.prepend(card('dash-card ld-card'));
  };
})();
