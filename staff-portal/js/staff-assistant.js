// The assistant window of the staff portal. The answers come from modules/shared/js/assistant.js. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit, $ = id => document.getElementById(id), panel = $('staffAiPanel'), box = $('staffAiMsgs'), chips = $('staffAiChips'), inp = $('staffAiInput'), fab = $('staffAiFab');
  if (!K || !window.vxAssistant || !panel) return;
  const bot = window.vxAssistant.create('staff'), PAGE = { pick: 'cbsNavRegistration', regHub: 'cbsNavRegistration', 'mod-accounts': 'cbsNavRegistration', 'mod-shares': 'cbsNavRegistration', paymentView: 'cbsNavPayment', loanView: 'cbsNavLoan', reportsView: 'cbsNavReports', financeView: 'cbsNavFinance', searchView: 'cbsNavSearch', inboxView: 'cbsNavInbox', adminView: 'cbsNavAdmin' };
  const signedIn = () => !!K.me() && !document.body.classList.contains('auth-mode') && window.vxAccess?.mode !== 'blocked';
  let busy = false;
  function add(cls, text) {
    const d = document.createElement('div');
    d.className = 'sai-msg ' + cls; d.style.whiteSpace = 'pre-line'; d.textContent = text; box.append(d); box.scrollTop = box.scrollHeight;
    return d;
  }
  function offer(list) {
    chips.replaceChildren(...list.map(t => { const b = document.createElement('button'); b.type = 'button'; b.className = 'sai-chip'; b.textContent = t; b.onclick = () => ask(t); return b; }));
    box.scrollTop = box.scrollHeight;
  }
  async function ask(q) {
    if (!q || busy) return;
    busy = true; add('usr', q);
    try {
      if (!signedIn()) throw new Error('Sign in first. The assistant works only after sign-in.');
      const r = await bot.ask(q), d = add('bot', r.text), nav = r.go && $(PAGE[r.go]);
      if (nav && !nav.hidden) {
        const b = document.createElement('button');
        b.type = 'button'; b.className = 'sai-chip'; b.textContent = 'Open the page'; b.style.cssText = 'display:block;margin-top:8px'; b.onclick = () => { toggleStaffAi(false); navTo(r.go); }; d.append(b); box.scrollTop = box.scrollHeight;
      }
      offer(r.more.length ? r.more : bot.starters);
    } catch (e) { add('bot', e.message); } finally { busy = false; }
  }
  window.sendStaffAi = () => { const q = inp.value.trim(); inp.value = ''; ask(q); };
  const toggle = window.toggleStaffAi;
  window.toggleStaffAi = function (force) {
    if (!signedIn()) { toggle(false); return; }
    toggle(force);
    if (!box.children.length) { add('bot', bot.hello); offer(bot.starters); }
  };
  fab.addEventListener('click', () => window.toggleStaffAi());
  fab.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); window.toggleStaffAi(); } });
  // The button is there only while somebody is signed in. A new sign-in starts with an empty window.
  let who = null;
  const show = () => {
    const on = signedIn(), id = on ? K.me().id : null;
    fab.hidden = !on; fab.style.display = on ? '' : 'none';
    if (id === who) return;
    who = id; bot.forget(); box.replaceChildren(); chips.replaceChildren(); toggle(false);
  };
  show(); setInterval(show, 1000);
})();
