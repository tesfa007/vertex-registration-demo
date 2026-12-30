// Admin > Backup: a Super Admin downloads a copy of all data. The dashboard reminds after a week. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, isSuper } = K, num = n => Number(n || 0).toLocaleString('en-US');
  const age = d => d === null ? 'No backup has been downloaded yet.' : d === 0 ? 'The last backup is from today.' : `The last backup is ${num(d)} day${d === 1 ? '' : 's'} old.`;

  window.vxBackupPage = async el => {
    const s = await rpc('backup_state');
    el.innerHTML = `<section class="as-card"><h2>Backup</h2><p class="as-sub">One file with all members, accounts, shares, loans, transactions, settings and the audit log. Download it every week and after big changes.</p>
      <p style="margin:14px 0"><b>${esc(age(s.days))}</b></p><p class="as-err" role="alert" hidden></p><button type="button" class="as-btn" data-make>Download a backup</button>
      <div class="as-sub" style="margin-top:16px"><p><b>Keep the file safe.</b> It holds the personal data of every member. Save it in a place only the management can open, not in a chat or an email.</p>
      <p>Not in the file: passwords, and the photos and ID scans themselves (${num(s.files)} now). To put a backup back, ask your developer. This page only downloads.</p></div></section>
      <section class="as-card"><h2>Last downloads</h2>${s.last.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>When</th><th>Who</th><th>Size</th></tr></thead><tbody>${s.last.map(x => `<tr><td>${esc(when(x.at))}</td><td>${esc(x.name)}</td><td>${esc(x.reference)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">None yet.</p>'}</section>`;
    const btn = el.querySelector('[data-make]'), err = el.querySelector('.as-err');
    btn.onclick = async () => {
      btn.disabled = true; btn.textContent = 'Collecting the data'; err.hidden = true;
      try {
        const b = await rpc('make_backup'), bad = Object.keys(b.rows || {}).filter(t => b.tables[t]?.length !== b.rows[t]);
        if (b.kind !== 'vertex-backup' || !b.records || bad.length) throw new Error('The backup is not complete. Please try again.');
        const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([JSON.stringify(b)], { type: 'application/json' }));
        a.download = `vertex-backup-${new Date(b.made_at).toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' })}.json`; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 60000);
        say(`Backup with ${num(b.records)} records downloaded`); await window.vxBackupPage(el);
      } catch (e) { err.textContent = e.message; err.hidden = false; btn.disabled = false; btn.textContent = 'Download a backup'; }
    };
  };

  // On the dashboard, only for a Super Admin and only when the last backup is a week old.
  window.vxBackupNote = async box => {
    if (!isSuper()) return;
    const s = await rpc('backup_state').catch(() => null); if (!s || s.days !== null && s.days < 7 || box.querySelector('[data-backup]')) return;
    const n = document.createElement('section'); n.className = 'dash-card ld-card'; n.dataset.backup = '';
    n.innerHTML = `<div class="dash-card-header" style="margin:0"><div><h3 class="dash-card-title">Time for a backup</h3><p class="dash-card-sub">${esc(age(s.days))} The database makes none by itself.</p></div><button type="button" class="as-btn">Open Backup</button></div>`;
    n.querySelector('button').onclick = e => { e.stopPropagation(); window.navTo('adminView'); K.openAdmin('backup'); };
    box.prepend(n);
  };
})();
