// Settings & Configuration, Batch Jobs: work the system does by itself at a chosen time. The database runs the jobs
// (run_due_batch_jobs, every 10 minutes); this page sets them up and shows the results. Load after live-data.js and confirmations.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  const css = document.createElement('style');
  css.textContent = `.bj-sub{margin:0;font-size:13px;line-height:1.5;color:var(--mut)}.bj-start{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(230px,100%),1fr));gap:10px;margin-top:14px}.bj-start button{all:unset;box-sizing:border-box;display:flex;flex-direction:column;justify-content:flex-start;cursor:pointer;padding:14px 16px;border-radius:12px;border:1px solid rgba(21,79,75,.2);background:#fff}.bj-start button:hover{border-color:var(--pri);background:#F1FAF6}.bj-start button:focus-visible{outline:2px solid var(--pri);outline-offset:2px}
    .bj-start b{display:block;font-size:14px}.bj-start small{display:block;margin-top:4px;font-size:12.5px;line-height:1.45;color:var(--mut)}.bj-table{min-width:680px}.bj-table td{vertical-align:top}.bj-table small{line-height:1.45;color:var(--mut)}.bj-table .as-row{flex-wrap:wrap}.bj-words{display:flex;flex-wrap:wrap;gap:6px;align-items:center;font-size:12.5px;color:var(--mut)}.bj-like{margin:0;padding:12px 14px;border-radius:10px;border:1px solid rgba(21,79,75,.16);background:#fff;font-size:13px;line-height:1.5;overflow-wrap:anywhere}.bj-like small{display:block;color:var(--mut);margin-bottom:4px}.bj-like b{display:block}.bj-say{margin:12px 0 0;padding:12px 14px;border-radius:10px;background:#F1FAF6;font-size:13px;line-height:1.5}
    .vx-off{display:none!important}`;
  document.head.appendChild(css);
  const DAYS = [[1, 'Monday'], [2, 'Tuesday'], [3, 'Wednesday'], [4, 'Thursday'], [5, 'Friday'], [6, 'Saturday'], [7, 'Sunday']];
  // What the system can fill in, with an example. Which of them fit a job is said by the database (batch_words).
  const FILL = { first_name: ['First name', 'Abebe'], name: ['Full name', 'Abebe Kebede'], amount: ['Amount', 'ETB 1,250.00'], date: ['Payment date', '5 Jan 2027'], days: ['Days late', '12 days'], loan: ['Loan number', 'LN-000123'], branch: ['Branch', 'Bole'] };
  // days / every: [label, first value]. branch: can be for one branch only.
  const KINDS = {
    loan_due: { group: 'Members', name: 'Remind members before a loan payment', help: 'Each payment is reminded once. Late loans have their own job.', days: ['Days before the payment', 3], branch: true, start: { pattern: 'daily', time: '08:00' } },
    loan_late: { group: 'Members', name: 'Remind members with a late loan', help: 'The standard message says how many days late and how much is due.', days: ['Start after this many days late', 1], every: ['Days between two reminders', 7], branch: true, start: { pattern: 'daily', time: '09:00' } },
    saving_behind: { group: 'Members', name: 'Remind members of the monthly saving', help: 'Only members who are behind get it.', every: ['Days between two reminders', 14], branch: true, start: { pattern: 'monthly', month_day: 25, time: '08:00' } },
    birthday: { group: 'Members', name: 'Wish members a happy birthday', help: 'Every member gets it once a year, on the date of birth in the registration.', only: 'daily', branch: true, start: { pattern: 'daily', time: '08:00' } },
    member_message: { group: 'Members', name: 'Send a message to all members', help: 'The same text to every approved member.', never: 'daily', branch: true, start: { pattern: 'once', time: '08:00' } },
    staff_late: { group: 'Staff', name: 'Tell staff about late loans', help: 'Each branch hears about its own loans. Super Admins hear about all.', days: ['Days late or more', 1], branch: true, start: { pattern: 'weekly', week_day: 1, time: '08:00' } },
    staff_work: { group: 'Staff', name: 'Tell staff about work that waits', help: 'Transactions, members, accounts, shares and loans that wait for an approval.', days: ['Waiting longer than (days)', 1], branch: true, start: { pattern: 'daily', time: '08:00' } },
    day_summary: { group: 'Staff', name: 'Send a summary to managers', help: 'Deposits, withdrawals, loans, new members and waiting work, by the day they were entered. Each branch gets its own figures, Super Admins get the total. A job before 12:00 counts up to yesterday, a later one includes today.', days: ['Days to add up', 1], branch: true, start: { pattern: 'daily', time: '08:00' } },
    quiet_accounts: { group: 'Staff', name: 'Tell staff about accounts without activity', help: 'Interest, dividends and fees do not count as activity.', days: ['No activity for (days)', 180], branch: true, start: { pattern: 'monthly', month_day: 1, time: '08:00' } },
    staff_message: { group: 'Staff', name: 'Send a message to staff', help: 'It arrives under Messages, in your name.', branch: true, start: { pattern: 'weekly', week_day: 1, time: '08:00' } },
    savings_interest: { group: 'Finance', name: 'Prepare the savings interest of last month', help: 'Only prepares the list. No money moves until the list is approved under Finance, Interest and Dividends.', start: { pattern: 'monthly', month_day: 1, time: '06:00' } },
    auto_repay: { group: 'Finance', name: 'Take loan payments from savings', help: 'Only for loans where the member agreed, in the app or on paper at the branch. It takes what is due that day, and tries again the next day when there is not enough money.', only: 'daily', branch: true, start: { pattern: 'daily', time: '07:00' } },
    standing_orders: { group: 'Finance', name: 'Send standing orders', help: 'Fixed transfers that members asked for and another person approved. Each payment day is sent once. When money is missing it tries again on the next days.', only: 'daily', branch: true, start: { pattern: 'daily', time: '08:00' } },
    backup_reminder: { group: 'System', name: 'Remind Super Admins of the backup', help: 'Only when the last backup is too old.', days: ['Last backup older than (days)', 7], start: { pattern: 'weekly', week_day: 5, time: '15:00' } },
    tidy: { group: 'System', name: 'Remove old codes and read notifications', help: 'Removes codes that no longer work and notifications that were read. Accounts, transactions and the audit log are never touched.', days: ['Keep read notifications for (days)', 180], start: { pattern: 'monthly', month_day: 1, time: '02:00' } }
  };
  const nth = n => n + (n % 100 > 10 && n % 100 < 14 ? 'th' : ['th', 'st', 'nd', 'rd'][n % 10] || 'th');
  const day = d => new Date(d + 'T12:00:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });
  const tomorrow = () => new Date(Date.parse(data.today + 'T12:00:00Z') + 864e5).toISOString().slice(0, 10);
  const often = j => ({ once: `Once, ${day(j.start)}`, daily: 'Every day', weekly: `Every ${DAYS[(j.week_day || 1) - 1][1]}`, monthly: `Every month on the ${nth(j.month_day)}` })[j.pattern] + ` at ${j.time}` + (j.end ? `, until ${day(j.end)}` : '');
  const STATE = { Active: ['On', 'ok'], Paused: ['Paused', 'wait'], Finished: ['Finished', ''] }, RUN = { Done: 'ok', Failed: 'bad' };
  let data = null, home = null;

  const card = (title, sub, body, right = '') => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title}</h3><p class="dash-card-sub">${sub}</p></div>${right}</div>${body}</section>`;
  function draw() {
    const { jobs, runs, can_edit: edit, clock } = data, used = new Set(jobs.map(j => j.kind)), left = Object.entries(KINDS).filter(([k]) => !used.has(k));
    const clockText = (clock.on ? 'Looks for work every 10 minutes.' : 'Jobs that are due run while someone is signed in to the staff portal.') + (clock.last ? ` Last look ${esc(when(clock.last))}.` : '');
    const row = j => `<tr><td><b>${esc(j.name)}</b><br><small>${esc([KINDS[j.kind]?.name !== j.name && (KINDS[j.kind]?.name || j.kind), KINDS[j.kind]?.branch && (j.branch || 'All branches'), j.params?.title && data.words[j.kind]?.title && 'own wording'].filter(Boolean).join(', '))}</small></td><td>${esc(often(j))}</td><td>${pill(...STATE[j.status])}<br><small>${j.next ? 'Next ' + esc(when(j.next)) : ''}</small></td>
      <td>${j.last ? `${pill(j.last.status, RUN[j.last.status] || '')}<br><small>${esc(j.last.text)}<br>${esc(when(j.last.at))}</small>` : '<small>Has not run yet</small>'}</td>
      ${edit ? `<td><div class="as-row"><button type="button" class="as-btn alt sm" data-do="run" data-id="${esc(j.id)}">Run now</button><button type="button" class="as-btn alt sm" data-do="edit" data-id="${esc(j.id)}">Edit</button>${j.status === 'Finished' ? '' : `<button type="button" class="as-btn alt sm" data-do="${j.status === 'Active' ? 'pause' : 'start'}" data-id="${esc(j.id)}">${j.status === 'Active' ? 'Pause' : 'Start'}</button>`}<button type="button" class="as-btn alt sm" data-do="remove" data-id="${esc(j.id)}">Remove</button></div></td>` : ''}</tr>`;
    home.innerHTML = card('Batch jobs', `Work the system does by itself at the time you choose. ${clockText}`,
      jobs.length ? `<div class="as-table-wrap"><table class="dash-table bj-table"><thead><tr><th>Job</th><th>When</th><th>Status</th><th>Last result</th>${edit ? '<th></th>' : ''}</tr></thead><tbody>${jobs.map(row).join('')}</tbody></table></div>` : `<p class="as-empty">No batch job yet.${edit ? ' Choose one below to start.' : ''}</p>`,
      edit ? '<button type="button" class="as-btn sm" data-do="new">New batch job</button>' : '')
      + (edit && left.length ? card('Ready-made jobs', 'Press one, check the time and save', `<div class="bj-start">${left.map(([k, x]) => `<button type="button" data-kind="${k}"><b>${esc(x.name)}</b><small>${esc(x.help)}</small></button>`).join('')}</div>`) : '')
      + card('Results', 'The latest 50 runs', runs.length ? `<div class="as-table-wrap"><table class="dash-table bj-table"><thead><tr><th>When</th><th>Job</th><th>Result</th><th>Started by</th></tr></thead><tbody>${runs.map(r => `<tr><td>${esc(when(r.at))}</td><td><b>${esc(r.name)}</b></td><td>${pill(r.status, RUN[r.status] || '')}<br><small>${esc(r.text)}</small></td><td>${r.by ? esc(r.by) : 'The system'}</td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">Nothing has run yet.</p>')
      + `<p class="bj-sub" style="margin:0 4px 20px">Interest and late payment penalties of loans need no job. The system counts them every day. Only two jobs move money: Take loan payments from savings, and Send standing orders. Both only where the member agreed. Member messages go to the app, not by SMS.</p>`;
  }
  async function load() { data = await rpc('batch_page'); if (home) draw(); }

  async function form(j) {
    const branches = (await K.loadBranches().catch(() => null)) || [], isNew = !j.id;
    const f = (cls, label, inner, note = '') => `<label class="${cls}">${label}${inner}${note ? `<small>${note}</small>` : ''}</label>`, groups = [...new Set(Object.values(KINDS).map(k => k.group))];
    const d = dialog(isNew ? 'New batch job' : 'Edit batch job', `<div class="as-form">
      ${f('full', 'What the job does', `<select class="pay-input" name="kind" required>${groups.map(g => `<optgroup label="${g}">${Object.entries(KINDS).filter(([, x]) => x.group === g).map(([k, x]) => `<option value="${k}" ${k === j.kind ? 'selected' : ''}>${esc(x.name)}</option>`).join('')}</optgroup>`).join('')}</select>`, '<span data-help></span>')}
      ${f('full', 'Name', `<input class="pay-input" name="name" required minlength="3" maxlength="80" value="${esc(j.name || '')}">`)}
      ${f('x-days', '<span data-dl></span>', '<input class="pay-input" name="days" type="number" min="1" inputmode="numeric" required>')}${f('x-every', '<span data-el></span>', '<input class="pay-input" name="every" type="number" min="1" max="90" inputmode="numeric" required>')}
      ${f('full x-msg', 'Title', `<input class="pay-input" name="title" minlength="3" maxlength="80" required value="${esc(j.params?.title || '')}">`)}${f('full x-msg', 'Message', `<textarea class="pay-input" name="text" rows="3" minlength="5" maxlength="500" required>${esc(j.params?.text || '')}</textarea>`)}
      <div class="full x-msg"><div class="bj-words" data-words></div><div class="bj-like" style="margin-top:10px" data-like></div></div>
      ${f('full x-branch', 'Branch', `<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), j.branch_id, 'All branches')}</select>`)}
      ${f('', 'How often', `<select class="pay-input" name="pattern">${opts([['once', 'Once'], ['daily', 'Every day'], ['weekly', 'Every week'], ['monthly', 'Every month']], j.pattern)}</select>`)}${f('', 'Time', '<input class="pay-input" name="time" type="time" required>', 'Addis Ababa time')}
      ${f('x-week', 'Day of the week', `<select class="pay-input" name="week_day">${opts(DAYS, j.week_day || 1)}</select>`)}${f('x-month', 'Day of the month', `<select class="pay-input" name="month_day">${opts(Array.from({ length: 31 }, (_, i) => [i + 1, i === 30 ? '31 (last day)' : String(i + 1)]), j.month_day || 1)}</select>`, 'A shorter month uses its last day')}
      ${f('', '<span data-sl></span>', `<input class="pay-input" name="start" type="date" required min="${isNew ? data.today : ''}" value="${esc(j.start || data.today)}">`)}${f('x-end', 'Last day (optional)', `<input class="pay-input" name="end" type="date" value="${esc(j.end || '')}">`)}</div>
      <button type="button" class="as-btn alt sm" data-try style="margin-top:14px">See what it would do now</button><div class="bj-say" role="status" hidden></div>`, {
      save: isNew ? 'Create job' : 'Save changes', onSave: async () => { await rpc('save_batch_job', { p_id: j.id || null, p: read() }); say(isNew ? 'Batch job created' : 'Batch job saved'); await load(); }
    });
    const el = d.querySelector('form').elements, box = d.querySelector('.bj-say');
    const read = () => Object.fromEntries([...el].filter(e => e.name && !e.disabled).map(e => [e.name, e.value]));
    let auto = isNew && !j.name;
    const show = (cls, on) => d.querySelectorAll('.' + cls).forEach(l => { l.classList.toggle('vx-off', !on); l.querySelectorAll('input,select,textarea').forEach(i => { i.disabled = !on; }); });
    // Own words: the last field the person wrote in gets the word that is pressed.
    let into = el.text; [el.title, el.text].forEach(i => { i.onfocus = () => { into = i; }; i.oninput = () => like(); });
    const words = () => data.words[el.kind.value];
    const like = () => { const w = words(); if (!w) return; const fill = t => t.replace(/\{([^{}]*)\}/g, (a, k) => w.fields.includes(k) ? FILL[k][1] : a); d.querySelector('[data-like]').innerHTML = `<small>${el.kind.value === 'staff_message' ? 'Staff will read' : 'Example of what a member will read'}</small><b>${esc(fill(el.title.value))}</b>${esc(fill(el.text.value))}`; };
    const chips = () => {
      const w = words(), box = d.querySelector('[data-words]'); if (!w) return;
      box.innerHTML = (w.fields.length ? `Add to the message: ${w.fields.map(k => `<button type="button" class="as-btn alt sm" data-word="${k}">${FILL[k][0]}</button>`).join('')}` : '') + (w.title ? '<button type="button" class="as-btn alt sm" data-standard>Standard wording</button>' : ''); box.hidden = !box.innerHTML;
    };
    d.querySelector('[data-words]').onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.word) { const t = `{${b.dataset.word}}`; if (into.value.length + t.length <= into.maxLength) into.setRangeText(t, into.selectionStart, into.selectionEnd, 'end'); into.focus(); } else { el.title.value = words().title; el.text.value = words().text; }
      like();
    };
    const set = first => {
      const k = KINDS[el.kind.value];
      d.querySelector('[data-help]').textContent = k.help;
      show('x-days', !!k.days); show('x-every', !!k.every); show('x-msg', !!words()); if (words() && first) { el.title.value = j.params?.title || words().title || ''; el.text.value = j.params?.text || words().text || ''; } chips(); like(); show('x-branch', !!k.branch);
      if (k.days) { d.querySelector('[data-dl]').textContent = k.days[0]; if (first) el.days.value = j.params?.days || k.days[1]; } if (k.every) { d.querySelector('[data-el]').textContent = k.every[0]; if (first) el.every.value = j.params?.every || k.every[1]; }
      [...el.pattern.options].forEach(o => { o.disabled = o.value === k.never || (!!k.only && o.value !== k.only); }); if (el.pattern.selectedOptions[0].disabled) el.pattern.value = k.only || 'once';
      show('x-week', el.pattern.value === 'weekly'); show('x-month', el.pattern.value === 'monthly'); show('x-end', el.pattern.value !== 'once'); d.querySelector('[data-sl]').textContent = el.pattern.value === 'once' ? 'Day' : 'First day';
      box.hidden = true;
    };
    const fresh = () => { const s = KINDS[el.kind.value].start; el.pattern.value = s.pattern; el.time.value = s.time; el.week_day.value = s.week_day || 1; el.month_day.value = s.month_day || 1; el.start.value = s.pattern === 'once' ? tomorrow() : data.today; if (auto) el.name.value = KINDS[el.kind.value].name; };
    el.name.oninput = () => { auto = false; };
    if (isNew) fresh(); else el.time.value = j.time;
    el.kind.onchange = () => { j.params = {}; if (isNew) fresh(); set(true); }; el.pattern.onchange = () => set(); set(true);
    d.querySelector('[data-try]').onclick = async e => {
      if (!d.querySelector('form').reportValidity()) return; e.target.disabled = true;
      try { const r = await rpc('preview_batch_job', { p: read() }); box.innerHTML = `<b>Now it would do this:</b> ${esc(r.text)}.<br>${r.next ? `First run by itself: ${esc(when(r.next))}.` : 'This day and time have passed. Choose a later one.'} Nothing was sent or changed.`; } catch (x) { box.textContent = x.message; }
      box.hidden = false; e.target.disabled = false;
    };
  }

  async function act(b) {
    if (b.dataset.kind) return form({ kind: b.dataset.kind });
    const j = data.jobs.find(x => x.id === b.dataset.id), k = b.dataset.do;
    if (k === 'new') return form({ kind: 'loan_due' });
    if (!j) return;
    if (k === 'edit') return form({ ...j, params: { ...j.params } });
    if (k === 'run') {
      const r = await K.sure('Run this job now?', { yes: 'Yes, run it now', text: `${j.name}. The planned times stay the same.`, run: () => rpc('run_batch_job', { p_id: j.id }) });
      if (r) { await load(); K.finished(r.result.status === 'Failed' ? 'The job failed' : r.result.status, [r.result.text + '.'], { no: r.result.status === 'Failed' }); }
      return;
    }
    if (k === 'remove') { if (!await K.sure('Remove this job?', { yes: 'Yes, remove it', red: true, text: `${j.name} will not run any more. Its results stay in the list.`, run: () => rpc('set_batch_job', { p_id: j.id, p_status: 'Removed' }) })) return; say('Batch job removed'); }
    else { await rpc('set_batch_job', { p_id: j.id, p_status: k === 'pause' ? 'Paused' : 'Active' }); say(k === 'pause' ? 'Batch job paused' : 'Batch job started'); }
    await load();
  }
  window.vxBatchJobs = async box => {
    home = document.createElement('div'); const mine = home; await load(); if (mine !== home) return; box.replaceChildren(home);
    home.onclick = e => { const b = e.target.closest('[data-do],[data-kind]'); if (b) act(b).catch(x => say(x.message, true)); };
  };
  // Helps out when the clock of the database is not running. The database refuses when it is not needed.
  const tick = () => { if (!document.hidden && window.vertexAuthProfile && window.vxAccess?.mode !== 'blocked') rpc('batch_tick').catch(() => { }); };
  document.addEventListener('vx:access', () => setTimeout(tick, 8000)); setInterval(tick, 15 * 60000);
})();
