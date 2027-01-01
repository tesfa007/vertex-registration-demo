// Messages and notifications for every staff role, and the customer SMS pages in Admin.
// Load after live-data.js. The database decides who may read or send; nothing here grants access.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, say, rpc, rows, dialog, download, opts, pill, isSuper, can, me, head, tabs, table, act, loadBranches, loadGroups, roleName } = K;
  const sb = () => window.vertexSupabase;
  const TZ = { timeZone: 'Africa/Addis_Ababa' };
  const when = d => d ? new Date(d).toLocaleString('en-GB', { ...TZ, dateStyle: 'medium', timeStyle: 'short' }) : '';
  const today = () => new Date().toLocaleDateString('en-CA', TZ);
  const shift = n => new Date(Date.now() + n * 864e5).toLocaleDateString('en-CA', TZ);
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: '2-digit', month: 'short' });
  const num = n => Number(n || 0).toLocaleString('en-US');
  const blocked = () => !me() || window.vxAccess?.mode === 'blocked';
  const phoneForms = q => { const d = q.replace(/\D/g, '').replace(/^(00)?251|^0/, ''); return d.length === 9 ? ['0' + d, d, '251' + d, '+251' + d] : []; };
  async function findMember(text) {
    const q = text.trim(); if (!q) throw new Error('Enter a member number or phone number');
    const cols = 'id, full_name, member_number, phone, user_id';
    let r = await rows(sb().from('members').select(cols).eq('member_number', q.toUpperCase()).limit(2));
    if (!r.length && phoneForms(q).length) r = await rows(sb().from('members').select(cols).in('phone', phoneForms(q)).limit(2));
    if (!r.length) throw new Error('No customer has that member number or phone');
    if (r.length > 1) throw new Error('More than one customer has this phone. Use the member number');
    return r[0];
  }
  // SMS count: 160 plain characters, or 70 when the text has Amharic or other special letters.
  const parts = t => { const plain = /^[\x20-\x7e\n\r]*$/.test(t), n = t.length, [one, many] = plain ? [160, 153] : [70, 67]; return n <= one ? 1 : Math.ceil(n / many); };

  /* ================= for every staff member ================= */
  const KINDS = [
    ['waiting_tx', 'Transactions waiting for approval', () => can('branch.approve')], ['waiting_member', 'Members to verify, and members who leave', () => can('kyc.verify_branch')],
    ['waiting_account', 'Accounts and shares waiting for approval', () => can('branch.approve')], ['waiting_loan', 'Loans waiting for a decision or payout', () => can('finance.disburse_loan') || !!me().committee_members?.is_active],
    ['waiting_cost', 'Costs, bad loans and equipment waiting for approval', () => can('branch.approve')], ['my_report', 'My daily report to submit', () => true], ['waiting_report', 'Daily reports waiting for my approval', () => true],
    ['waiting_password', 'Staff who forgot their password', () => isSuper()], ['result', 'Answers to my own requests, and summaries', () => true]
  ];
  const GO = {
    waiting_tx: ['cbsNavPayment', () => { window.navTo('paymentView'); window.openPayTab('authorize'); }], waiting_loan: ['cbsNavLoan', () => window.vxLoanPanel ? window.vxLoanPanel() : window.navTo('loanView')],
    mass: ['cbsNavPayment', () => { window.navTo('paymentView'); window.openPayTab('mass'); }],
    app: ['cbsNavPayment', () => { window.navTo('paymentView'); window.openPayTab('app'); }],
    aml: ['cbsNavAudit', () => { window.navTo('auditView'); window.openAuditTab('aml'); }],
    waiting_cost: ['cbsNavFinance', () => { window.navTo('financeView'); window.openFinTab('costs'); }],
    exit: ['cbsNavRegistration', () => { window.navTo('regHub'); window.openRegModule('leaving', document.querySelector('[data-reg-mod=leaving]')); }],
    reserve: ['cbsNavFinance', () => { window.navTo('financeView'); window.openFinTab('profitLoss'); }],
    budget: ['cbsNavFinance', () => { window.navTo('financeView'); window.openFinTab('budget'); }],
    bad: ['cbsNavFinance', () => { window.navTo('financeView'); window.openFinTab('badLoans'); }],
    assets: ['cbsNavFinance', () => { window.navTo('financeView'); window.openFinTab('assets'); }],
    waiting_password: ['cbsNavAdmin', () => { window.navTo('adminView'); K.openAdmin('users'); }],
    my_report: ['cbsNavReports', () => window.navTo('reportsView')],
    waiting_member: ['cbsNavRegistration', () => window.navTo('regHub')], waiting_account: ['cbsNavRegistration', () => window.openAccountsModule()]
  };
  const ui = { msg: null, bell: null, counts: {}, told: null };
  const setBadge = (btn, n) => { const b = btn.querySelector('.cbs-nav-badge'); b.textContent = n > 99 ? '99+' : n || ''; b.hidden = !n; };
  let notices = [];
  async function loadNotices() {
    const [n, r] = await Promise.all([rows(sb().from('staff_notices').select('*').order('created_at', { ascending: false }).limit(50)), rows(sb().from('staff_notice_reads').select('notice_id').eq('user_id', me().id))]);
    const read = new Set(r.map(x => x.notice_id)), p = me();
    // Super Admins can read every notice, but their inbox shows only the ones meant for them.
    const forMe = x => x.audience === 'all' || (x.audience === 'user' && x.target_id === p.id) || (x.audience !== 'user' && p.role !== 'super_admin' && x.sender_id !== p.id) || (x.audience === 'branch' && x.target_id === p.branch_id);
    notices = n.filter(forMe).map(x => ({ ...x, unread: !read.has(x.id) && x.sender_id !== p.id }));
    return notices;
  }
  const seen = new Set();
  async function check() {
    if (blocked() || document.hidden || !ui.msg) return;
    try {
      const [c] = await Promise.all([rpc('inbox_counts'), loadNotices()]);
      const unread = notices.filter(x => x.unread);
      ui.counts = { ...c, notices: unread.length };
      setBadge(ui.msg, (c.chats || 0) + (c.customers || 0) + unread.length); setBadge(ui.bell, c.notifications || 0);
      msgBox?.querySelectorAll('[data-tab]').forEach(b => { b.querySelector('.ms-count')?.remove(); const n = ui.counts[b.dataset.tab]; if (n) b.insertAdjacentHTML('beforeend', ` <span class="ms-count">${n}</span>`); });
      if (c.latest && ui.told !== null && ui.told !== c.latest.id && !document.querySelector('dialog[open]')) say(c.latest.title + '. ' + c.latest.body);
      ui.told = c.latest?.id || ui.told || '';
      if (unread.some(x => x.urgent && !seen.has(x.id)) && !document.querySelector('dialog[open]')) openMessages('notices', null, true);
    } catch (_) { }
  }

  // Messages and Notifications are pages like the others, so the menu item stays lit until another page is opened.
  function page(id) {
    window.view(id);
    const box = document.createElement('div');
    document.querySelector(`#${id} [data-page]`).replaceChildren(box);
    return box;
  }

  async function openBell() {
    const box = page('bellView');
    box.innerHTML = '<p class="as-empty">Loading</p>';
    let d;
    try { d = await rpc('my_notifications'); } catch (x) { box.innerHTML = `<p class="as-err">${esc(x.message)}</p>`; return; }
    const kinds = KINDS.filter(k => k[2]()), goOf = n => /Leaving Members\.$/.test(n.body) ? 'exit' : /Finance, Bad Loans\.$/.test(n.body) ? 'bad' : /Finance, Budget\.$/.test(n.body) ? 'budget' : /Finance, Asset Management\.$/.test(n.body) ? 'assets' : n.kind === 'waiting_cost' && /reserve/i.test(n.title) ? 'reserve' : /Auditing, Money Laundering\.$/.test(n.body) ? 'aml' : n.title.startsWith('Transfer file') ? 'mass' : n.title.startsWith('Payment from the app') ? 'app' : /Open Reports, Daily Reports\.$/.test(n.body) ? 'my_report' : n.kind;
    box.innerHTML = `<div data-list>${d.list.map(n => {
      const go = GO[goOf(n)], open = go && !document.getElementById(go[0])?.hidden;
      return `<div class="as-notice ${n.read_at ? '' : 'new'}"><h3>${esc(n.title)}</h3><p>${esc(n.body)}</p><div class="ms-line"><span class="as-sub">${esc(when(n.created_at))}</span>${open ? `<button type="button" class="as-btn alt sm" data-go="${goOf(n)}">Open</button>` : ''}</div></div>`;
    }).join('') || '<p class="as-empty">No notifications yet. You are told here when work waits for you or a request of yours is answered.</p>'}</div>
      <details class="as-acc"><summary>Choose what you are told about</summary><div>${kinds.map(k => `<label class="as-check"><input type="checkbox" data-kind="${k[0]}" ${d.muted.includes(k[0]) ? '' : 'checked'}> <span>${esc(k[1])}</span></label>`).join('')}</div></details>`;
    box.onclick = e => { const b = e.target.closest('[data-go]'); if (b) GO[b.dataset.go][1](); };
    box.onchange = e => {
      if (!e.target.dataset.kind) return;
      const shown = kinds.map(k => k[0]), off = [...box.querySelectorAll('[data-kind]')].filter(x => !x.checked).map(x => x.dataset.kind);
      act(() => rpc('save_notification_settings', { p_muted: [...d.muted.filter(m => !shown.includes(m)), ...off] }), 'Choice saved');
    };
    const ids = d.list.filter(n => !n.read_at).map(n => n.id);
    if (ids.length) rpc('mark_notifications_read', { p_ids: ids }).then(check).catch(() => { });
  }

  let msgBox = null;
  // An urgent notice comes up over the work (popup); everything else opens as a page.
  async function openMessages(tab = 'chats', openId = null, popup = false) {
    const box = msgBox = popup ? dialog('Messages', '<div data-m></div>') : page('inboxView');
    if (popup) box.classList.add('ms-dialog'); else box.innerHTML = '<div data-m></div>';
    const root = box.querySelector('[data-m]'), desk = can('messages.customers');
    let list = [], current = openId, timer = null, turn = 0;
    box.addEventListener('close', () => { clearInterval(timer); if (msgBox === box) msgBox = null; check(); });
    const mark = n => n ? ` <span class="ms-count">${n}</span>` : '';
    const draw = async () => {
      const mine = ++turn;
      root.innerHTML = `<div class="as-tabs" role="tablist">${[['chats', 'Colleagues'], ...(desk ? [['customers', 'Customers']] : []), ['notices', 'Notices']].map(([k, l]) => `<button type="button" role="tab" aria-selected="${k === tab}" data-tab="${k}">${l}${mark(ui.counts[k])}</button>`).join('')}</div><div data-p><p class="as-empty">Loading</p></div>`;
      const p = root.querySelector('[data-p]');
      try {
        if (tab === 'notices') {
          const all = await loadNotices(); if (mine !== turn) return;
          p.innerHTML = all.map(x => `<div class="as-notice ${x.unread ? 'new' : ''}"><h3>${esc(x.title)} ${x.urgent ? pill('Urgent', 'bad') : ''}</h3><p>${esc(x.body)}</p><div class="as-sub">${esc(x.sender_name)}, ${esc(when(x.created_at))}</div></div>`).join('') || '<p class="as-empty">No notices.</p>';
          const ids = all.filter(x => x.unread).map(x => x.id); ids.forEach(i => seen.add(i));
          if (ids.length) { await rpc('mark_notices_read', { p_ids: ids }); }
          return;
        }
        p.innerHTML = `<div class="ms-chat"><div class="ms-side"><button type="button" class="as-btn" data-new>${tab === 'customers' ? 'Write to a customer' : 'New message'}</button><div data-list></div></div><div class="ms-main" data-main></div></div>`;
        await refresh(); if (mine !== turn) return;
        showChat();
      } catch (x) { p.innerHTML = `<p class="as-err">${esc(x.message)}</p>`; }
    };
    const refresh = async () => {
      list = (await rpc('chat_list')).filter(c => c.customer === (tab === 'customers'));
      const side = root.querySelector('[data-list]'); if (!side) return;
      side.innerHTML = list.map(c => `<button type="button" class="ms-item ${c.unread ? 'new' : ''}" data-id="${c.id}" ${c.id === current ? 'aria-current="true"' : ''}><b>${esc(c.title)}</b><span>${c.last_mine ? 'You: ' : c.customer && c.last_ours ? esc(c.last_from) + ': ' : ''}${esc(c.last)}</span><small>${esc(when(c.last_at))}${c.unread ? '<i data-fresh style="font-style:normal;font-weight:700;color:#0B7F5F">, new</i>' : ''}</small></button>`).join('')
        || `<p class="as-empty">${tab === 'customers' ? 'No customer has written yet.' : 'No conversations yet.'}</p>`;
    };
    let last = '';
    const showChat = async () => {
      const main = root.querySelector('[data-main]'); if (!main) return;
      root.querySelector('.ms-chat').classList.toggle('open', !!current);
      if (!current) { main.innerHTML = '<p class="as-empty">Choose a conversation, or start a new one.</p>'; return; }
      const c = list.find(x => x.id === current);
      main.innerHTML = `<div class="ms-top"><button type="button" class="as-btn alt sm ms-back" data-back>Back</button><div><b>${esc(c?.title || 'Conversation')}</b><div class="as-sub" data-people></div></div></div><div class="ms-log" data-log tabindex="0" aria-live="polite"></div>
        <div class="ms-write"><textarea class="pay-input" rows="2" maxlength="2000" aria-label="Message" placeholder="Write a message"></textarea><button type="button" class="as-btn" data-send>Send</button></div>`;
      last = ''; await pull(); check();
      main.querySelector('textarea').onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); send(); } };
    };
    const pull = async () => {
      const id = current, r = await rpc('chat_open', { p_thread: id }), log = root.querySelector('[data-log]');
      if (!log || id !== current) return;
      const key = r.messages.at(-1)?.id + r.messages.length; if (key === last) return;
      const c = list.find(x => x.id === id), item = root.querySelector(`[data-id="${id}"]`); if (c) c.unread = false; item?.classList.remove('new'); item?.querySelector('[data-fresh]')?.remove();
      if (last) { refresh().catch(() => { }); check(); } // something new came in while the chat is open
      last = key;
      root.querySelector('[data-people]').textContent = r.people?.length > 2 ? r.people.join(', ') : '';
      log.innerHTML = r.messages.map(m => `<div class="ms-b ${m.mine ? 'mine' : ''}"><small>${esc(m.mine ? 'You' : m.from)}, ${esc(when(m.at))}</small><p>${esc(m.body)}</p></div>`).join('');
      log.scrollTop = log.scrollHeight;
    };
    const send = async () => {
      const t = root.querySelector('.ms-write textarea'), b = root.querySelector('[data-send]'), text = t.value.trim();
      if (!text || b.disabled) return;
      b.disabled = true;
      if (await act(() => rpc('chat_send', { p_thread: current, p_body: text }))) { t.value = ''; await act(async () => { await pull(); await refresh(); }); check(); }
      b.disabled = false; t.focus();
    };
    root.onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.tab) { tab = b.dataset.tab; current = null; draw(); }
      else if (b.dataset.id) { current = b.dataset.id; root.querySelectorAll('.ms-item').forEach(x => x.toggleAttribute('aria-current', x === b)); act(showChat); }
      else if (b.dataset.back !== undefined) { current = null; act(async () => { await refresh(); await showChat(); }); }
      else if (b.dataset.send !== undefined) send();
      else if (b.dataset.new !== undefined) (tab === 'customers' ? newCustomer : newChat)(async id => { current = id; await refresh(); await showChat(); });
    };
    let tick = 0;
    timer = setInterval(() => { if (!box.isConnected || (!popup && box.closest('[hidden]'))) return clearInterval(timer); if (document.hidden) return; if (current) pull().catch(() => { }); if (tab !== 'notices' && ++tick % 5 === 0) refresh().catch(() => { }); }, 6000);
    await draw();
  }
  async function newChat(done) {
    let people;
    try { people = await rpc('message_directory'); } catch (x) { return say(x.message, true); }
    const roles = [...new Set(people.map(p => p.role))], branches = [...new Map(people.map(p => [p.branch, p.branch])).keys()].sort();
    dialog('New message', `<div class="as-form"><label>Role<select class="pay-input" name="role">${opts(roles.map(r => [r, r === 'super_admin' ? 'Super Admin' : roleName(r)]), '', 'All roles')}</select></label><label>Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b, b]), '', 'All branches')}</select></label>
      <label class="full">Find a name<input class="pay-input" type="search" name="q" autocomplete="off"></label><fieldset class="full"><legend>Send to <span data-n></span></legend><button type="button" class="as-btn alt sm" data-all>Select everyone shown</button><div class="ms-people" data-p></div></fieldset>
      <label class="full">Subject (optional)<input class="pay-input" name="subject" maxlength="120"></label><label class="full">Message<textarea class="pay-input" name="body" rows="4" required maxlength="2000"></textarea></label></div>`, {
      save: 'Send message', onOpen: f => {
        const picked = f.picked = new Set(), box = f.querySelector('[data-p]');
        const shown = () => people.filter(p => (!f.role.value || p.role === f.role.value) && (!f.branch.value || p.branch === f.branch.value) && p.name.toLowerCase().includes(f.q.value.trim().toLowerCase()));
        const draw = () => { box.innerHTML = shown().map(p => `<label class="as-check"><input type="checkbox" value="${p.id}" ${picked.has(p.id) ? 'checked' : ''}> <span>${esc(p.name)}<small>${esc((p.role === 'super_admin' ? 'Super Admin' : roleName(p.role)) + ', ' + p.branch)}</small></span></label>`).join('') || '<p class="as-sub">Nobody matches.</p>'; f.querySelector('[data-n]').textContent = picked.size ? `(${picked.size} chosen)` : ''; };
        [f.role, f.branch].forEach(x => { x.onchange = draw; }); f.q.oninput = draw;
        box.onchange = e => { e.target.checked ? picked.add(e.target.value) : picked.delete(e.target.value); draw(); };
        f.querySelector('[data-all]').onclick = () => { shown().forEach(p => picked.add(p.id)); draw(); };
        draw();
      }, onSave: async (f, d) => {
        if (!f.picked.size) throw new Error('Choose at least one colleague');
        const id = await rpc('start_chat', { p_users: [...f.picked], p_subject: d.get('subject'), p_body: d.get('body') });
        await done(id);
      }
    });
  }
  const newCustomer = done => dialog('Write to a customer', '<div class="as-form"><label class="full">Member number or phone<input class="pay-input" name="m" required placeholder="VTX0018100"></label><label class="full">Message<textarea class="pay-input" name="body" rows="4" required maxlength="2000"></textarea><small>They read it in the mobile app. Customers without an app sign-in can only get an SMS.</small></label></div>', {
    save: 'Send message', onSave: async (f, d) => { const m = await findMember(d.get('m')); await done(await rpc('message_customer', { p_member: m.id, p_body: d.get('body') })); }
  });

  function mount() {
    const admin = document.getElementById('cbsNavAdmin');
    if (ui.msg || !admin) return;
    const make = (id, label, icon, fn) => {
      const b = document.createElement('button');
      b.type = 'button'; b.className = 'cbs-nav-item'; b.id = id;
      b.innerHTML = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">${icon}</svg><span>${label}</span><span class="cbs-nav-badge" hidden></span>`;
      b.onclick = fn; admin.before(b); return b;
    };
    ui.msg = make('cbsNavInbox', 'Messages', '<rect x="2" y="4" width="20" height="16" rx="2"/><path d="m22 7-10 6L2 7"/>', () => openMessages());
    ui.bell = make('cbsNavBell', 'Notifications', '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.7 21a2 2 0 0 1-3.4 0"/>', openBell);
    setInterval(check, 30000);
    window.addEventListener('focus', check);
  }

  /* ================= Admin: customer SMS ================= */
  let events = [];
  const evLabel = c => c === 'custom' ? 'Written by staff' : events.find(e => e.event === c)?.label || c;
  const evOpts = (sel, first) => `<option value="">${esc(first)}</option>` + [...new Set(events.map(e => e.category))].map(c => `<optgroup label="${esc(c)}">${opts(events.filter(e => e.category === c).map(e => [e.event, e.label]), sel)}</optgroup>`).join('');
  const provider = async () => {
    const [list, o] = await Promise.all([rows(sb().from('sms_providers').select('*').order('name')), rpc('sms_overview', { p_from: today(), p_to: today() })]);
    return Object.assign(list, { now: o });
  };
  const NO_PROVIDER = '<p class="as-warn">No SMS provider is switched on, so nothing is sent to phones. Messages wait in the queue.</p>';
  const warnNow = o => !o.provider ? NO_PROVIDER : o.last_accepted ? '' : `<p class="as-warn">${esc(o.provider)} is switched on but has not accepted any message yet. Messages wait in the queue until the send-sms function is connected.</p>`;
  const warn = list => warnNow(list.now);
  const RESULT = { Sent: ['Accepted', 'ok'], Failed: ['Failed', 'bad'], Queued: ['Waiting', 'wait'], Processing: ['Being sent', 'wait'], Cancelled: ['Cancelled', ''] };
  const state = s => pill(...(RESULT[s] || [s, '']));
  const TABS = [['overview', 'Overview'], ['send', 'Send message'], ['sent', 'Sent'], ['failed', 'Failed'], ['queue', 'In queue'], ['templates', 'Templates'], ['auto', 'Automatic messages'], ['providers', 'Providers'], ['notices', 'Staff notices']];
  let tab = 'overview';
  const again = t => { if (t) tab = t; K.openAdmin('messages'); };
  window.vxMessagesPage = async el => {
    el.innerHTML = head('Message management', 'Send SMS to customers, follow delivery, and keep templates and the provider. Staff notices are here too.') + tabs(TABS, tab) + '<div data-b></div>';
    el.querySelector('.as-tabs').onclick = e => { const b = e.target.closest('[data-tab]'); if (b) again(b.dataset.tab); };
    events = await rows(sb().from('sms_events').select('*').order('sort'));
    await PAGES[tab](el.querySelector('[data-b]'));
  };

  const period = { from: shift(-29), to: today() };
  const PAGES = {
    async overview(b) {
      const o = await rpc('sms_overview', { p_from: period.from, p_to: period.to });
      const every = Math.ceil(o.days.length / 10);
      const span = o.days.length > 62 ? 'week' : 'day';
      let pts = o.days.map((d, i) => ({ ...d, label: day(d.day), short: i % every ? '' : day(d.day) }));
      if (span === 'week') { const w = []; o.days.forEach((d, i) => { if (i % 7 === 0) w.push({ label: 'Week from ' + day(d.day), short: w.length % 6 ? '' : day(d.day), accepted: 0, failed: 0 }); w.at(-1).accepted += d.accepted; w.at(-1).failed += d.failed; }); pts = w; }
      b.innerHTML = `${warnNow(o)}<form class="as-tools"><label class="ld-f">From<input class="pay-input" type="date" name="from" required value="${period.from}"></label><label class="ld-f">To<input class="pay-input" type="date" name="to" required value="${period.to}"></label><button class="as-btn">Show</button></form>
        ${K.tiles([['Sending attempts', num(o.attempts), 'Repeated attempts included'], ['Accepted by provider', num(o.accepted), 'Not proof that it arrived'], ['Failed attempts', num(o.failed), 'The provider refused or did not answer']])}
        ${K.card('Queue now', o.provider ? 'Provider: ' + o.provider : 'All dates', `<div class="as-kv"><div><span>Waiting</span><b class="big">${num(o.queue.waiting)}</b></div><div><span>Being sent</span><b class="big">${num(o.queue.processing)}</b></div><div><span>Failed</span><b class="big">${num(o.queue.failed)}</b></div><div><span>Oldest waiting</span>${esc(when(o.queue.oldest) || 'None')}</div><div><span>Automatic messages on</span>${o.events_on} of ${events.length}</div></div>`)}
        ${K.card(span === 'week' ? 'Attempts per week' : 'Attempts per day', 'Accepted and failed.', `<div class="ms-days">${K.bars(pts, [{ key: 'accepted', name: 'Accepted', cls: 'a' }, { key: 'failed', name: 'Failed', cls: 'b' }], num)}</div>`)}
        ${K.card('Per provider', '', '<div data-prov></div>')}${K.card('Latest 20 attempts', '', '<div data-rec></div>')}`;
      b.querySelector('form').onsubmit = e => { e.preventDefault(); const f = e.target; if (f.from.value > f.to.value) return say('The first date is after the last date', true); period.from = f.from.value; period.to = f.to.value; again(); };
      table(b.querySelector('[data-prov]'), o.providers, [['Provider', p => p.provider], ['Accepted', p => p.accepted], ['Failed', p => p.failed], ['Accepted (%)', p => Math.round(p.accepted / (p.accepted + p.failed) * 100)]], { name: 'sms-providers', empty: 'No attempts in this period.' });
      table(b.querySelector('[data-rec]'), o.recent, [['Time', r => r.at, r => esc(when(r.at))], ['Message', r => evLabel(r.event || 'custom')], ['Phone', r => r.phone], ['Result', r => r.accepted ? 'Accepted' : 'Failed', r => pill(r.accepted ? 'Accepted' : 'Failed', r.accepted ? 'ok' : 'bad') + (r.reason ? `<div class="as-sub">${esc(r.reason)}</div>` : '')], ['Provider', r => r.provider], ['Provider message ID', r => r.provider_message_id || '']], { name: 'sms-attempts', empty: 'No attempts in this period.' });
    },

    async send(b) {
      const [all, templates, prov] = await Promise.all([loadBranches(), rows(sb().from('message_templates').select('*').is('event', null).eq('status', 'Active').order('name')), provider()]);
      const mine = all.filter(x => isSuper() || x.id === me().branch_id);
      b.innerHTML = warn(prov) + `<form class="as-card"><h2>Message to customers</h2><div class="as-form"><label>Send to<select class="pay-input" name="audience">${opts([['member', 'One customer'], ['branch', 'All customers of a branch'], ...(isSuper() ? [['all', 'All customers']] : [])])}</select></label>
        <label data-k="member">Member number or phone<input class="pay-input" name="member" placeholder="VTX0018100"></label><label data-k="branch">Branch<select class="pay-input" name="branch">${opts(mine.map(x => [x.id, x.name]))}</select></label>
        <label>Start from a template<select class="pay-input" name="tpl">${opts(templates.map(t => [t.id, t.name]), '', 'None')}</select></label><label>Priority<select class="pay-input" name="priority">${opts([['Normal', 'Normal'], ['High', 'High, sent first'], ['Low', 'Low, sent last']])}</select></label>
        <label class="full">Message<textarea class="pay-input" name="body" rows="4" required maxlength="480"></textarea><small data-len></small></label></div><button class="as-btn" style="margin-top:12px">Review before sending</button></form>`;
      const f = b.querySelector('form');
      const sync = () => { f.querySelectorAll('[data-k]').forEach(x => { x.hidden = x.dataset.k !== f.audience.value; }); f.querySelector('[data-len]').textContent = `${f.body.value.length} of 480 characters. Filled in for each customer: {name} {member_number} {branch} {organization}`; };
      f.oninput = sync; sync();
      f.tpl.onchange = () => { const t = templates.find(x => x.id === f.tpl.value); if (t) { f.body.value = t.body; sync(); } };
      f.onsubmit = async e => {
        e.preventDefault(); const btn = f.querySelector('.as-btn'); btn.disabled = true;
        await act(async () => {
          const a = f.audience.value, target = a === 'branch' ? f.branch.value : a === 'member' ? (await findMember(f.member.value)).id : null, body = f.body.value;
          const p = await rpc('preview_customer_messages', { p_audience: a, p_target: target, p_body: body });
          if (!p.count) throw new Error(p.rejected && !p.bad_phone ? 'This customer did not pass the ID check, so no message is sent' : p.bad_phone ? 'The phone number is not a valid mobile number' : 'No customer matches');
          if (p.longest > 480) throw new Error(`With the names filled in, the message is too long (${p.longest} characters, 480 allowed)`);
          dialog('Check before sending', `<div class="as-kv"><div><span>Customers who get it</span><b class="big">${num(p.count)}</b></div><div><span>Left out, wrong phone</span><b class="big">${num(p.bad_phone)}</b></div><div><span>Left out, rejected ID check</span><b class="big">${num(p.rejected)}</b></div><div><span>SMS per customer</span><b class="big">${Math.max(...p.sample.map(s => parts(s.text)))}</b></div></div>
            <h3 class="ms-h">${p.count > 5 ? 'First 5 messages' : 'Exact messages'}</h3>${p.sample.map(s => `<div class="as-notice"><div class="as-sub">${esc(s.name)}, ${esc(s.phone)}</div><p>${esc(s.text)}</p></div>`).join('')}
            ${p.bad.length ? `<details class="as-acc"><summary>Wrong phone numbers</summary><div>${p.bad.map(x => `<div class="as-sub">${esc(x.name)} (${esc(x.member_number || 'no number')}): ${esc(x.phone || 'empty')}</div>`).join('')}</div></details>` : ''}
            ${p.repeated_at ? `<label class="as-check as-warn"><input type="checkbox" name="repeat" required> <span>The same message was queued on ${esc(when(p.repeated_at))}. Send it to them again.</span></label>` : ''}`, {
            save: `Add ${num(p.count)} to the queue`, onSave: async d => {
              const n = await rpc('queue_customer_messages', { p_audience: a, p_target: target, p_body: body, p_priority: f.priority.value, p_repeat: !!d.repeat?.checked });
              say(`${num(n)} message${n === 1 ? '' : 's'} added to the queue`); again('queue');
            }
          });
        });
        btn.disabled = false;
      };
    },
    sent: b => register(b, 'sent'), failed: b => register(b, 'failed'), queue: b => register(b, 'queue'),

    async templates(b) {
      const [list, names] = await Promise.all([rows(sb().from('message_templates').select('*').order('name')), rpc('staff_names').catch(() => ({}))]);
      const ev = t => events.find(e => e.event === t.event);
      b.innerHTML = `<div class="as-card">${isSuper() ? '<button type="button" class="as-btn" data-new style="margin-bottom:12px">New template</button>' : ''}<div data-t></div></div>`;
      if (isSuper()) b.querySelector('[data-new]').onclick = () => templateForm();
      table(b.querySelector('[data-t]'), list, [['Name', t => t.name, t => `<b>${esc(t.name)}</b>${t.description ? `<div class="as-sub">${esc(t.description)}</div>` : ''}`], ['Category', t => ev(t)?.category || 'Written by staff'], ['Type', t => ev(t)?.kind || ''], ['Step', t => ev(t)?.step || ''],
        ['Default', t => t.is_default ? 'Yes' : 'No'], ['Status', t => t.status, t => pill(t.status, t.status === 'Active' ? 'ok' : '')], ['Created by', t => names[t.created_by] || 'System'], ['Created', t => t.created_at, t => esc(when(t.created_at))]], {
        name: 'sms-templates', filters: [['categories', t => ev(t)?.category || 'Written by staff'], ['statuses', t => t.status]], empty: 'No templates yet.',
        actions: () => [['view', 'View'], ...(isSuper() ? [['edit', 'Edit']] : [])], onAction: (a, t) => a === 'edit' ? templateForm(t) : templateView(t, ev(t), names)
      });
    },

    async auto(b) {
      const list = await rows(sb().from('message_templates').select('*').eq('is_default', true)), prov = await provider();
      b.innerHTML = warn(prov) + `<div class="as-card"><h2>Automatic messages</h2><p class="as-sub">When one is on, each customer gets the default template as soon as the event happens. Messages that wait more than 24 hours are not sent any more.</p>${events.map(e => {
        const t = list.find(x => x.event === e.event);
        return `<div class="as-decide"><div style="flex:1;min-width:220px"><b>${esc(e.label)}</b> ${pill(e.enabled ? 'On' : 'Off', e.enabled ? 'ok' : '')}<div class="as-sub">${esc(t ? t.body : 'No default template')}</div></div>${isSuper() ? `<button type="button" class="as-btn sm ${e.enabled ? 'danger' : 'alt'}" data-e="${esc(e.event)}">${e.enabled ? 'Switch off' : 'Switch on'}</button>` : ''}</div>`;
      }).join('')}</div>`;
      b.onclick = async x => { const c = x.target.closest('[data-e]'); if (!c) return; const e = events.find(y => y.event === c.dataset.e); c.disabled = true; if (await act(() => rpc('set_sms_event', { p_event: e.event, p_enabled: !e.enabled }), `${e.label}: ${e.enabled ? 'off' : 'on'}`)) again(); else c.disabled = false; };
    },

    async providers(b) {
      const list = await provider(), o = list.now;
      b.innerHTML = warn(list) + `<div class="as-card">${isSuper() ? '<button type="button" class="as-btn" data-new style="margin-bottom:12px">Add provider</button>' : ''}<div data-t></div>
        <p class="as-sub" style="margin-top:12px">Last message a provider accepted: ${esc(when(o.last_accepted) || 'none yet')}. The key or password of the provider is never entered here. It belongs in the Supabase secrets of the send-sms function.</p></div>`;
      const edit = p => dialog(p ? 'Edit provider' : 'Add provider', `<div class="as-form"><label>Name<input class="pay-input" name="name" required maxlength="60" value="${esc(p?.name)}" placeholder="Afro Message"></label><label>Code<input class="pay-input" name="code" required pattern="[a-z0-9_\\-]{2,30}" value="${esc(p?.code)}" placeholder="afromessage"><small>The send-sms function uses this code.</small></label>
        <label class="full">Sender name (optional)<input class="pay-input" name="sender_name" maxlength="20" value="${esc(p?.sender_name)}"><small>As registered with the provider.</small></label><label class="full">Notes (optional)<textarea class="pay-input" name="notes" rows="2" maxlength="300">${esc(p?.notes)}</textarea><small>Do not write a password here.</small></label>
        <label class="as-check full"><input type="checkbox" name="is_active" ${p?.is_active ? 'checked' : ''}> <span>Use this provider<small>Only one provider is used at a time. Waiting messages go out once the send-sms function is connected.</small></span></label></div>`, {
        save: 'Save provider', onSave: async (f, d) => { await rpc('save_sms_provider', { p_id: p?.id || null, p_data: { ...Object.fromEntries(d), is_active: f.is_active.checked } }); say('Provider saved'); again(); }
      });
      if (isSuper()) b.querySelector('[data-new]').onclick = () => edit();
      table(b.querySelector('[data-t]'), list, [['Name', p => p.name, p => `<b>${esc(p.name)}</b>${p.notes ? `<div class="as-sub">${esc(p.notes)}</div>` : ''}`], ['Code', p => p.code], ['Sender name', p => p.sender_name || ''], ['Status', p => p.is_active ? 'In use' : 'Off', p => pill(p.is_active ? 'In use' : 'Off', p.is_active ? 'ok' : '')]], { name: 'providers', empty: 'No provider yet.', actions: isSuper() ? () => [['edit', 'Edit']] : null, onAction: (_, p) => edit(p) });
    },

    async notices(b) {
      const all = await loadBranches(), mine = all.filter(x => isSuper() || x.id === me().branch_id);
      const [sent, people, groups] = await Promise.all([rows(sb().from('staff_notices').select('*').order('created_at', { ascending: false }).limit(200)), rows(sb().from('profiles').select('id, full_name, branch_id').neq('role', 'customer').order('full_name')), isSuper() ? loadGroups() : []]);
      const targets = { branch: mine.map(x => [x.id, x.name]), group: groups.map(g => [g.id, g.name]), user: people.map(p => [p.id, p.full_name]) };
      const label = n => n.audience === 'all' ? 'All staff' : (targets[n.audience].find(t => t[0] === n.target_id) || [0, K.nice(n.audience)])[1];
      b.innerHTML = `<form class="as-card"><h2>New notice</h2><div class="as-form"><label>Send to<select class="pay-input" name="audience">${opts([...(isSuper() ? [['all', 'All staff']] : []), ['branch', 'A branch'], ...(isSuper() ? [['group', 'A user group']] : []), ['user', 'One person']])}</select></label>
        <label data-tg>Which one<select class="pay-input" name="target"></select></label><label class="full">Title<input class="pay-input" name="title" required maxlength="120"></label><label class="full">Message<textarea class="pay-input" name="body" rows="4" required maxlength="2000"></textarea></label>
        <label class="as-check full"><input type="checkbox" name="urgent"> <span>Urgent<small>Opens by itself on their screen.</small></span></label></div><button class="as-btn" style="margin-top:12px">Send notice</button></form><div class="as-card" data-t></div>`;
      const form = b.querySelector('form'), sync = () => { const l = targets[form.audience.value]; form.querySelector('[data-tg]').hidden = !l; form.target.innerHTML = l ? opts(l) : ''; };
      form.audience.onchange = sync; sync();
      form.onsubmit = async e => { e.preventDefault(); const f = new FormData(form), n = form.querySelector('.as-btn'); n.disabled = true; if (await act(() => rpc('send_staff_notice', { p_audience: f.get('audience'), p_target: f.get('target') || null, p_title: f.get('title'), p_body: f.get('body'), p_urgent: form.urgent.checked }), 'Notice sent')) { again(); check(); } else n.disabled = false; };
      table(b.querySelector('[data-t]'), sent, [['Date', n => n.created_at, n => esc(when(n.created_at))], ['Title', n => n.title, n => `<b>${esc(n.title)}</b><div class="as-sub">${esc(n.body.slice(0, 90))}</div>`], ['To', label], ['From', n => n.sender_name], ['Type', n => n.urgent ? 'Urgent' : 'Normal', n => pill(n.urgent ? 'Urgent' : 'Normal', n.urgent ? 'bad' : '')]], { name: 'notices', empty: 'No notices yet.' });
    }
  };

  /* ---------- sent, failed and queue lists: searched and paged in the database ---------- */
  const PAGE = 25;
  async function register(b, kind) {
    const q = kind === 'queue', prov = await provider(), o = prov.now;
    const timeName = { sent: 'Accepted', failed: 'Failed', queue: 'Added' }[kind];
    b.innerHTML = warn(prov) + (q ? `<div class="as-card"><div class="as-kv">${[['Waiting', o.queue.waiting], ['Being sent', o.queue.processing], ['Failed', o.queue.failed]].map(([l, n]) => `<div><span>${l}</span><b class="big">${num(n)}</b></div>`).join('')}</div></div>` : '') + `<div class="as-card">
      <form class="as-tools"><label class="ld-f">Phone<input class="pay-input" name="phone" inputmode="tel" placeholder="0911223344"></label><label class="ld-f">Message<select class="pay-input" name="event">${evOpts('', 'All messages')}<option value="custom">Written by staff</option></select></label>
      ${q ? `<label class="ld-f">Status<select class="pay-input" name="status">${opts([['Queued', 'Waiting'], ['Processing', 'Being sent'], ['Cancelled', 'Cancelled']], 'Queued', 'All statuses')}</select></label><label class="ld-f">Priority<select class="pay-input" name="priority">${opts(['High', 'Normal', 'Low'].map(x => [x, x]), '', 'All priorities')}</select></label>` : ''}
      <label class="ld-f">From<input class="pay-input" type="date" name="from"></label><label class="ld-f">To<input class="pay-input" type="date" name="to"></label><button class="as-btn">Show</button><button type="button" class="as-btn alt" data-reset>Clear</button><button type="button" class="as-btn alt" data-csv>Export CSV</button>${q && isSuper() ? '<button type="button" class="as-btn danger" data-stop>Cancel all waiting</button>' : ''}</form>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Customer</th><th>Message</th><th>${timeName}</th>${q ? '<th>Priority</th><th>Tries</th>' : ''}${kind === 'failed' ? '<th>Reason</th>' : ''}${q ? '' : '<th>Provider</th>'}<th>Status</th><th>Actions</th></tr></thead><tbody></tbody></table></div>
      <div class="as-foot"><span data-count></span><span class="as-row"><button type="button" class="as-btn alt sm" data-p="-1">Previous</button><span data-page></span><button type="button" class="as-btn alt sm" data-p="1">Next</button></span></div></div>`;
    const f = b.querySelector('form'), tb = b.querySelector('tbody'); let page = 0, data = { rows: [], total: 0 }, turn = 0;
    const filter = () => Object.fromEntries([...new FormData(f)].filter(x => x[1]));
    const load = async () => {
      const mine = ++turn, r = await rpc('sms_list', { p_kind: kind, p_filter: { ...filter(), limit: PAGE, offset: page * PAGE } });
      if (mine !== turn) return; data = r;
      const pages = Math.max(1, Math.ceil(r.total / PAGE));
      if (page >= pages) { page = pages - 1; return load(); }
      tb.innerHTML = r.rows.map((m, i) => `<tr data-i="${i}"><td><b>${esc(m.member)}</b><div class="as-sub">${esc(m.phone || 'No phone')}</div></td><td class="ms-text">${esc(m.body)}<div class="as-sub">${esc(evLabel(m.event))}</div></td><td>${esc(when(m.at))}</td>${q ? `<td>${esc(m.priority)}</td><td style="white-space:nowrap">${m.attempts} of 3${m.next_retry_at ? `<div class="as-sub">Next ${esc(when(m.next_retry_at))}</div>` : ''}</td>` : ''}${kind === 'failed' ? `<td>${esc(m.error)}</td>` : ''}${q ? '' : `<td>${esc(m.provider || 'Not sent')}</td>`}<td>${state(m.status)}</td>
        <td><div class="as-row" style="flex-wrap:nowrap"><button type="button" class="as-btn alt sm" data-a="view">View</button>${m.status === 'Failed' ? '<button type="button" class="as-btn alt sm" data-a="retry">Send again</button>' : m.status === 'Queued' ? '<button type="button" class="as-btn danger sm" data-a="cancel">Cancel</button>' : ''}</div></td></tr>`).join('')
        || `<tr><td colspan="9" class="as-empty">${{ sent: 'No messages were accepted by a provider yet, or none match.', failed: 'No failed messages, or none match.', queue: 'No messages here, or none match.' }[kind]}</td></tr>`;
      b.querySelector('[data-count]').textContent = `${num(r.total)} message${r.total === 1 ? '' : 's'}`; b.querySelector('[data-page]').textContent = `Page ${page + 1} of ${pages}`;
      b.querySelector('[data-p="-1"]').disabled = !page; b.querySelector('[data-p="1"]').disabled = page >= pages - 1;
    };
    f.onsubmit = e => { e.preventDefault(); page = 0; act(load); };
    b.onclick = async e => {
      const x = e.target.closest('button'); if (!x) return;
      const m = data.rows[+x.closest('tr')?.dataset.i];
      if (x.dataset.p) { page += +x.dataset.p; act(load); }
      else if (x.dataset.reset !== undefined) { f.querySelectorAll('input, select').forEach(i => { i.value = ''; }); page = 0; act(load); }
      else if (x.dataset.stop !== undefined) { if (confirm('Cancel every waiting message of every branch? They will not be sent.')) act(async () => { const n = await rpc('cancel_waiting_messages'); say(`${num(n)} messages cancelled`); again(); }); }
      else if (x.dataset.csv !== undefined) act(async () => {
        const out = []; let r;
        do { r = await rpc('sms_list', { p_kind: kind, p_filter: { ...filter(), limit: 1000, offset: out.length } }); out.push(...r.rows); } while (r.rows.length === 1000);
        download('sms-' + kind, ['Customer', 'Member number', 'Phone', 'Message', 'Type', timeName, 'Priority', 'Tries', 'Reason', 'Provider', 'Provider message ID', 'Status'], out.map(m => [m.member, m.member_number, m.phone, m.body, evLabel(m.event), when(m.at), m.priority, m.attempts, m.error, m.provider, m.provider_message_id, (RESULT[m.status] || [m.status])[0]]));
      });
      else if (x.dataset.a === 'view') messageView(m);
      else if (x.dataset.a === 'retry') { if (await act(() => rpc('retry_customer_message', { p_id: m.id }), 'Back in the queue')) act(load); }
      else if (x.dataset.a === 'cancel') { if (await act(() => rpc('cancel_customer_message', { p_id: m.id }), 'Message cancelled')) again(); }
    };
    await load();
  }
  const kv = list => `<div class="as-kv">${list.map(([l, v]) => `<div><span>${esc(l)}</span>${v}</div>`).join('')}</div>`;
  const messageView = m => dialog('SMS message', kv([['Customer', esc(`${m.member} (${m.member_number || 'no number'})`)], ['Phone', esc(m.phone)], ['Status', state(m.status)], ['Message type', esc(evLabel(m.event))], ['Added', esc(when(m.created_at))], ['Added by', esc(m.created_by)], ['Provider', esc(m.provider || 'Not sent')], ['Provider message ID', esc(m.provider_message_id || 'None')]])
    + `<h3 class="ms-h">Message</h3><div class="as-notice"><p>${esc(m.body)}</p></div>${m.error ? `<h3 class="ms-h">Reason</h3><p class="as-err">${esc(m.error)}</p>` : ''}
    <h3 class="ms-h">Attempts</h3>${m.tries.map(t => `<div class="as-sub">${esc(when(t.at))}, ${esc(t.provider)}: ${t.accepted ? 'accepted' : 'failed, ' + esc(t.reason)}</div>`).join('') || '<p class="as-sub">Not tried yet.</p>'}
    <p class="as-sub" style="margin-top:12px">${m.status === 'Sent' ? 'Accepted by the provider does not prove that it arrived.' : m.status === 'Failed' ? 'A failed attempt does not prove that the customer got nothing.' : ''}</p>`);

  async function templateView(t, ev, names) {
    const log = await rows(sb().from('audit_logs').select('at, actor_name, action, changes').eq('entity', 'Message template').eq('record_id', t.id).order('id', { ascending: false }).limit(20)).catch(() => []);
    dialog('SMS template', kv([['Name', esc(t.name)], ['Status', pill(t.status, t.status === 'Active' ? 'ok' : '')], ['Event', esc(ev ? ev.label : 'Written by staff')], ['Default template', t.is_default ? 'Yes' : 'No'], ['Created by', esc(names[t.created_by] || 'System')], ['Created', esc(when(t.created_at))]])
      + `${t.description ? `<p class="as-sub" style="margin-top:10px">${esc(t.description)}</p>` : ''}<h3 class="ms-h">Message</h3><div class="as-notice"><p>${esc(t.body)}</p></div><h3 class="ms-h">History</h3>${log.map(l => `<details class="as-acc"><summary>${esc(l.action.replace('Message template ', '').replace(/^./, c => c.toUpperCase()))} by ${esc(l.actor_name)}, ${esc(when(l.at))}</summary><div>${Object.entries(l.changes).map(([k, v]) => `<div class="as-sub"><b>${esc(K.nice(k))}</b>: ${esc(v.from ?? 'empty')} → ${esc(v.to ?? 'empty')}</div>`).join('')}</div></details>`).join('') || '<p class="as-sub">No changes recorded that you can see.</p>'}`);
  }

  const SAMPLE = { name: 'Abebe Kebede', member_number: 'VTX0018100', branch: 'Main branch', organization: 'Vertex SACCO', amount: '1,250.00', account_number: '****4821', balance: '8,400.00', reference: 'TXN-1A2B3C4D', loan_number: 'LF-0000012', date: '23 Dec 2026 10:30' };
  function templateForm(t) {
    let step = 0;
    dialog(t ? 'Edit template' : 'New template', `<ol class="ms-steps">${['Details', 'Message', 'Preview'].map((s, i) => `<li data-s="${i}"><b>${i + 1}</b> ${s}</li>`).join('')}</ol>
      <div class="as-form" data-step="0"><label>Name<input class="pay-input" name="name" maxlength="60" value="${esc(t?.name)}"></label><label>Description (optional)<input class="pay-input" name="description" maxlength="120" value="${esc(t?.description)}"></label>
        <label>Used for<select class="pay-input" name="event">${evOpts(t?.event, 'Messages written by staff')}</select></label><label>Status<select class="pay-input" name="status">${opts([['Active', 'Active'], ['Inactive', 'Inactive']], t?.status || 'Active')}</select></label>
        <label class="as-check full" data-def><input type="checkbox" name="is_default" ${t?.is_default ? 'checked' : ''}> <span>Default template<small>The automatic message uses this one. It replaces the current default.</small></span></label></div>
      <div class="as-form" data-step="1"><label class="full">Message<textarea class="pay-input" name="body" rows="6" maxlength="480">${esc(t?.body)}</textarea><small data-len></small></label><div class="full"><div class="as-sub">Add a field the system fills in:</div><div class="as-row" data-fields style="margin-top:6px"></div></div></div>
      <div data-step="2"><p class="as-sub">With example values. Real messages use the details of each customer.</p><div class="as-notice"><p data-prev></p></div><p class="as-sub" data-size></p></div>
      <div class="as-row" style="justify-content:space-between;margin-top:14px"><button type="button" class="as-btn alt" data-prevstep>Back</button><button type="button" class="as-btn" data-next>Next</button></div>`, {
      save: 'Save template', onOpen: f => {
        const err = f.querySelector('.as-err'), foot = f.querySelector('footer .as-btn:not(.alt)');
        const fields = () => ['name', 'member_number', 'branch', 'organization', ...(events.find(e => e.event === f.event.value)?.fields || [])];
        const problem = i => {
          if (i === 0 && !f.elements.name.value.trim()) return 'The template needs a name';
          if (i === 1) { if (!f.body.value.trim()) return 'Write the message'; const bad = (f.body.value.match(/\{[^{}]*\}/g) || []).filter(x => !fields().includes(x.slice(1, -1))); if (bad.length) return 'These fields cannot be filled in here: ' + [...new Set(bad)].join(', '); }
        };
        const draw = () => {
          f.querySelectorAll('[data-step]').forEach(x => { x.hidden = +x.dataset.step !== step; }); f.querySelectorAll('[data-s]').forEach(x => { x.className = +x.dataset.s === step ? 'on' : ''; });
          f.querySelector('[data-def]').hidden = !f.event.value; if (!f.event.value) f.is_default.checked = false;
          f.querySelector('[data-fields]').innerHTML = fields().map(x => `<button type="button" class="as-btn alt sm" data-f="${x}">{${x}}</button>`).join('');
          f.querySelector('[data-len]').textContent = f.body.value.length + ' of 480 characters';
          const text = f.body.value.replace(/\{([^{}]*)\}/g, (m, k) => SAMPLE[k] ?? m);
          f.querySelector('[data-prev]').textContent = text; f.querySelector('[data-size]').textContent = `${text.length} characters, ${parts(text)} SMS. Amharic letters use more SMS than English ones.`;
          f.querySelector('[data-prevstep]').disabled = !step; f.querySelector('[data-next]').hidden = step === 2; foot.hidden = step !== 2;
        };
        const go = n => { const p = n > step ? problem(step) : null; err.hidden = !p; err.textContent = p || ''; if (!p) { step = n; draw(); } };
        f.querySelector('[data-next]').onclick = () => go(step + 1); f.querySelector('[data-prevstep]').onclick = () => go(step - 1);
        f.event.onchange = draw; f.body.oninput = () => { f.querySelector('[data-len]').textContent = f.body.value.length + ' of 480 characters'; };
        // Enter in a text box moves on instead of saving an unfinished template.
        f.addEventListener('keydown', e => { if (e.key === 'Enter' && e.target.matches('input') && step < 2) { e.preventDefault(); go(step + 1); } });
        f.querySelector('[data-fields]').onclick = e => { const k = e.target.dataset.f; if (!k) return; const x = f.body; x.setRangeText(`{${k}}`, x.selectionStart, x.selectionEnd, 'end'); x.focus(); x.oninput(); };
        draw();
      }, onSave: async (f, d) => { await rpc('save_message_template', { p_id: t?.id || null, p_data: { ...Object.fromEntries(d), is_default: f.is_default.checked } }); say('Template saved'); again(); }
    });
  }

  /* ---------- start ---------- */
  function start() { if (blocked()) return; mount(); if (!window.vxAccess?.must_change_password) check(); }
  document.addEventListener('vx:access', start);
  if (window.vxAccess !== undefined) start();
  window.vxInbox = { check, openMessages, openBell };
})();
