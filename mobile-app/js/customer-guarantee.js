// Guarantees of a loan in the app. The member offers property or papers with pictures, the own savings and shares, or asks
// another member, who says yes or no here. The database checks and keeps everything (my_guarantees, offer_guarantee,
// answer_guarantee, withdraw_guarantee). Load after customer-money.js and customer-future.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, { esc, rpc, etb } = A, P = 'html body #phoneStage#phoneStage ';
  const css = document.createElement('style');
  css.textContent = `${P}.vxg-bar{height:8px;border-radius:99px;background:rgba(128,140,130,.28);overflow:hidden;margin:8px 0 14px}${P}.vxg-bar i{display:block;height:100%;background:#2FBF66}${P}.vxg-h{margin:18px 0 2px;font-size:13px;font-weight:700}
    ${P}.vxg-l{display:block;margin:12px 0 6px;font-size:12.5px;font-weight:600}${P}.vxg-need{margin:10px 0 0;padding:12px 14px;border-radius:14px;border:1px solid rgba(128,140,130,.35);font-size:12.5px;line-height:1.5}${P}.vxg-need ul{margin:4px 0 0;padding-left:18px;list-style:disc}
    ${P}.vxg-pics{display:flex;flex-wrap:wrap;gap:8px}${P}.vxg-pics>*{position:relative;width:74px;height:74px;border-radius:14px;overflow:hidden}${P}.vxg-pics img{width:100%;height:100%;object-fit:cover}${P}.vxg-pics i{position:absolute;top:3px;right:3px;width:24px;height:24px;border-radius:99px;background:rgba(10,20,15,.8);color:#fff;font:600 12px/24px sans-serif;text-align:center}
    ${P}.vxg-add{border:1.5px dashed rgba(128,140,130,.7);background:transparent;color:inherit;font-size:12px;font-weight:700;cursor:pointer}${P}.vxi-row .vxg-no{color:#E5484D;opacity:1}${P}.vxg-two{display:flex;gap:8px;margin-top:14px}${P}.vxg-two .vxi-btn{min-height:48px;flex:1}${P}.vxg-two .vxr-pay{flex:2;margin:0}
    ${P}#guarBox .vxi-row{color:inherit}${P}:is(#succGuarBtn,#succGuar,#guarAsk)[hidden]{display:none!important}`;
  document.head.appendChild(css);
  const STATE = { Asked: 'Waits for the answer', Offered: 'The branch checks it', Accepted: 'Accepted', Refused: 'Not accepted' };
  let s = null;
  const load = async () => { s = await rpc('my_guarantees'); return s; };
  const fail = e => showToast(A.words(e));
  const field = (label, attr, small = '') => `<label class="vxg-l">${label}<div class="vxr-field" style="margin-top:6px"><input ${attr} aria-label="${label}"></div>${small ? `<span style="display:block;margin-top:4px;font-weight:400;opacity:.75">${small}</span>` : ''}</label>`;
  const money = 'inputmode="decimal" maxlength="12" autocomplete="off"', num = v => String(v).replace(/[^\d.]/g, '').replace(/(\..{0,2}).*/, '$1');
  const err = (p, t) => { const e = p.querySelector('.vxi-err'); e.textContent = t; if (t) e.scrollIntoView({ block: 'nearest' }); };

  /* ---------- the guarantees of one loan ---------- */
  async function loan(id) {
    try { await load(); } catch (e) { return fail(e); }
    const l = s.loans.find(x => x.id === id); if (!l) return showToast('This loan has no guarantees to show');
    const left = Math.max(0, l.amount - l.cover);
    const p = vxPanel('Guarantee for ' + l.product, `<p class="vxi-p">${l.open ? 'A loan needs a guarantee for the whole amount. You can use several together.' : 'These guarantees belong to your loan. They cannot change any more.'}</p>
      <div class="vxi-row" style="border:0;padding:0"><span>Covered</span><b>${etb(l.cover)} of ${etb(l.amount)}</b></div><div class="vxg-bar"><i style="width:${Math.min(100, Math.round(l.cover / l.amount * 100))}%"></i></div>
      ${l.list.map(g => `<div class="vxi-row"><div><b style="display:block;text-align:left">${esc(g.name)}</b><span class="${g.status === 'Refused' ? 'vxg-no' : ''}">${etb(g.amount)}. ${g.kind === 'member' && g.status === 'Refused' ? 'Said no' : STATE[g.status]}${g.note ? `. ${esc(g.note)}` : ''}</span></div>${l.open && g.status !== 'Refused' ? `<button type="button" class="vxi-btn" data-back="${g.id}">Take back</button>` : ''}</div>`).join('')}
      ${l.open && left > 0 ? `<div class="vxg-h">Add a guarantee</div>${s.on ? `<div class="vxi-row"><div><b style="display:block;text-align:left">Another member</b><span>Guarantees with savings and shares</span></div><button type="button" class="vxi-btn" data-go="member">Ask</button></div>
        ${l.list.some(g => g.kind === 'own' && g.status === 'Accepted') ? '' : `<div class="vxi-row"><div><b style="display:block;text-align:left">My savings and shares</b><span>${s.room >= 100 ? `Up to ${etb(s.room)}` : 'Nothing is free for this now'}</span></div>${s.room >= 100 ? '<button type="button" class="vxi-btn" data-go="own">Use</button>' : ''}</div>`}` : ''}
        <div class="vxi-row"><div><b style="display:block;text-align:left">Property or papers</b><span>${esc(s.kinds.map(k => k.name).join(', '))}</span></div><button type="button" class="vxi-btn" data-go="collateral">Add</button></div>` : ''}<p class="vxi-err" role="alert"></p>`);
    p.addEventListener('click', async e => {
      const b = e.target.closest('[data-back],[data-go]'); if (!b) return;
      if (b.dataset.go) return ({ member: askMember, own, collateral })[b.dataset.go](l, left);
      const g = l.list.find(x => x.id === b.dataset.back);
      const q = vxPanel('Take back', `<p class="vxi-p">${esc(g.name)} will no longer guarantee this loan. The loan may then not be approved.</p><p class="vxi-err" role="alert"></p><div class="vxg-two"><button type="button" class="vxi-btn" data-no>Keep it</button><button type="button" class="vxr-pay" data-yes>Take back</button></div>`);
      q.querySelector('[data-no]').onclick = () => loan(id);
      q.querySelector('[data-yes]').onclick = async () => { try { await rpc('withdraw_guarantee', { p_id: g.id }); loan(id); } catch (x) { err(q, A.words(x)); } };
    });
  }
  const send = (l, p, body, title, text) => rpc('offer_guarantee', { p: { loan: l.id, ...body } }).then(() => { p.remove(); vxHome.tell(title, text, ['Back to my loan', () => loan(l.id)]); }, e => err(p, A.words(e)));

  function askMember(l, left) {
    let who = null, turn = 0, timer = 0;
    const p = vxPanel('Ask another member', `<p class="vxi-p">Ask somebody you know well. The member sees your name, the loan and its purpose, and answers in the app.</p>${field('Member', 'data-to placeholder="Full name, member ID or phone" autocomplete="off" maxlength="80"')}<div data-found aria-live="polite" class="vxi-p" style="margin:8px 0 0"></div>
      ${field('Amount to guarantee (ETB)', `data-amt ${money} value="${left}"`)}<p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-ok>Ask this member</button>`);
    const to = p.querySelector('[data-to]'), am = p.querySelector('[data-amt]'), out = p.querySelector('[data-found]');
    const pick = m => { who = m; err(p, ''); out.textContent = `${m.name}, ${m.number}, ${m.branch}`; };
    to.oninput = () => {
      const v = to.value.trim(), mine = ++turn; who = null; out.textContent = ''; clearTimeout(timer); if (v.length < 3) return;
      if (!/^(vtx)?[\d\s+]{7,}$/i.test(v) && !/^\S{2,}(\s+\S{2,})+$/.test(v)) { out.textContent = 'Type the full name, or the whole member ID or phone number.'; return; }
      timer = setTimeout(async () => {
        let list; try { list = await rpc('find_member', { p_q: v }); } catch (e) { if (mine === turn) out.textContent = A.words(e); return; }
        if (mine !== turn) return; if (!list.length) { out.textContent = 'No member found. Check the name or number.'; return; }
        if (list.length === 1) return pick(list[0]);
        out.replaceChildren(...list.map(m => { const b = document.createElement('button'); b.type = 'button'; b.className = 'vxi-btn'; b.style.cssText = 'display:block;width:100%;margin-top:6px;text-align:left'; b.textContent = `${m.name}, ${m.number}, ${m.branch}`; b.onclick = () => pick(m); return b; }));
      }, 500);
    };
    am.oninput = () => { am.value = num(am.value); };
    p.querySelector('[data-ok]').onclick = () => {
      if (!who) return err(p, 'Choose the member first.'); if (!(+am.value >= 100)) return err(p, 'Enter the amount, ETB 100 or more.'); err(p, '');
      vxPin(`Ask ${who.name} to guarantee ${etb(+am.value)}`, () => send(l, p, { kind: 'member', to: who.to, amount: am.value }, 'Question sent', `${who.name} gets a message and answers in the app. You hear it here.`));
    };
  }
  function own(l, left) {
    const p = vxPanel('My savings and shares', `<p class="vxi-p">This part of your savings and shares stays with Vertex SACCO until the loan is repaid. You can take it back until the loan is approved.</p>${field('Amount (ETB)', `data-amt ${money} value="${Math.min(left, s.room)}"`, `Up to ${etb(Math.min(left, s.room))}`)}<p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-ok>Use as guarantee</button>`), am = p.querySelector('[data-amt]');
    am.oninput = () => { am.value = num(am.value); };
    p.querySelector('[data-ok]').onclick = () => { if (!(+am.value >= 100)) return err(p, 'Enter the amount, ETB 100 or more.'); err(p, ''); vxPin(`Guarantee ${etb(+am.value)} with my savings and shares`, () => send(l, p, { kind: 'own', amount: am.value }, 'Guarantee added', `Your savings and shares guarantee ${etb(+am.value)} of this loan.`)); };
  }
  function collateral(l) {
    const pics = [], p = vxPanel('Property or papers', `<label class="vxg-l" style="margin-top:0">Type<select class="vxi-sel" data-type style="margin:6px 0 0"><option value="">Choose</option>${s.kinds.map(k => `<option>${esc(k.name)}</option>`).join('')}</select></label><div data-need></div>
      ${field('Short name', 'data-name maxlength="100" placeholder="For example: house in Bole"')}<div data-details></div>${field('Owner', `data-owner maxlength="100" value="${esc(s.name)}"`)}${field('Value (ETB)', `data-value ${money}`, 'Your own estimate. The branch checks the value.')}
      <span class="vxg-l">Pictures of the papers</span><div class="vxg-pics" data-pics></div><p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-ok>Send to my branch</button>`);
    const q = x => p.querySelector(x), kind = () => s.kinds.find(k => k.name === q('[data-type]').value), v = q('[data-value]');
    v.oninput = () => { v.value = num(v.value); };
    q('[data-type]').onchange = () => {
      const k = kind(); q('[data-need]').innerHTML = k?.documents ? `<div class="vxg-need"><b>The branch needs</b><ul>${k.documents.split('\n').filter(t => t.trim()).map(t => `<li>${esc(t)}</li>`).join('')}</ul></div>` : '';
      q('[data-details]').innerHTML = (k?.details || []).map(t => field(esc(t), `data-detail="${esc(t)}" maxlength="100"`)).join('');
    };
    const draw = () => {
      q('[data-pics]').innerHTML = pics.map((x, i) => `<button type="button" data-out="${i}" style="border:0;padding:0;background:none;cursor:pointer" aria-label="Remove picture ${i + 1}"><img src="${x.url}" alt=""><i>✕</i></button>`).join('') + (pics.length < 6 ? '<button type="button" class="vxg-add" data-more>Add</button>' : '');
    };
    q('[data-pics]').onclick = e => {
      const out = e.target.closest('[data-out]'); if (out) { pics.splice(+out.dataset.out, 1); return draw(); }
      if (!e.target.closest('[data-more]')) return;
      const f = document.createElement('input'); f.type = 'file'; f.accept = 'image/*'; f.multiple = true;
      f.onchange = async () => { err(p, ''); for (const x of [...f.files].slice(0, 6 - pics.length)) try { const blob = await vxSmallPicture(x); pics.push({ blob, url: URL.createObjectURL(blob) }); } catch (er) { err(p, A.words(er)); } draw(); }; f.click();
    };
    draw();
    q('[data-ok]').onclick = async () => {
      const k = kind(), details = Object.fromEntries([...p.querySelectorAll('[data-detail]')].map(i => [i.dataset.detail, i.value.trim()])), gap = Object.keys(details).find(t => !details[t]);
      const no = !k ? 'Choose the type.' : q('[data-name]').value.trim().length < 3 ? 'Write a short name.' : gap ? `Fill in: ${gap}.` : q('[data-owner]').value.trim().length < 3 ? 'Write the name of the owner.' : !(+v.value > 0) ? 'Enter the value.' : !pics.length ? 'Add at least one picture of the papers.' : '';
      if (no) return err(p, no);
      const b = q('[data-ok]'); b.disabled = true; b.textContent = 'Sending…'; err(p, '');
      try {
        for (const x of pics) if (!x.path) { const path = await rpc('guarantee_doc_start', { p_member: s.member_id, p_ext: 'jpg' }), up = await A.sb().storage.from('member-docs').upload(path, x.blob, { contentType: 'image/jpeg', upsert: false }); if (up.error) throw new Error('A picture could not be saved. ' + up.error.message); x.path = path; }
        await send(l, p, { kind: 'collateral', category: k.name, name: q('[data-name]').value, owner: q('[data-owner]').value, value: v.value, details, docs: pics.map(x => x.path) }, 'Sent to your branch', 'The branch checks the papers and the value. Bring the original papers when the branch asks for them.');
      } catch (e) { err(p, A.words(e)); }
      b.disabled = false; b.textContent = 'Send to my branch';
    };
  }

  /* ---------- somebody asks this member ---------- */
  function question(g) {
    const enough = s.room >= g.amount;
    const p = vxPanel('Can you guarantee this loan?', `<div class="vxi-row"><span>Member</span><b>${esc(g.from)}<br>${esc(g.number || '')}</b></div><div class="vxi-row"><span>Loan</span><b>${esc(g.product)}<br>${etb(g.loan)}, ${g.months} months</b></div><div class="vxi-row"><span>What it is for</span><b>${esc(g.purpose || '')}</b></div><div class="vxi-row"><span>You guarantee</span><b>${etb(g.amount)}</b></div>
      <div class="vxg-need"><b>What a yes means</b><ul><li>${etb(g.amount)} of your savings and shares stays with Vertex SACCO until the loan is repaid.</li><li>If the loan is not repaid, you may have to pay this part.</li><li>You can step back until the loan is approved, not after that.</li></ul></div>
      <p class="vxi-err" role="alert">${enough ? '' : `You can guarantee up to ${etb(s.room)} now.`}</p><div class="vxg-two"><button type="button" class="vxi-btn" data-no>No</button><button type="button" class="vxr-pay" data-yes ${enough ? '' : 'disabled'}>Yes, I guarantee</button></div>`);
    const answer = yes => rpc('answer_guarantee', { p_id: g.id, p_yes: yes }).then(() => { p.remove(); vxHome.tell(yes ? 'You guarantee this loan' : 'Answer sent', yes ? `${g.from} gets a message. You find it here under Guarantor.` : `${g.from} gets a message that you do not guarantee the loan.`); openGuarantorModal(); }, e => err(p, A.words(e)));
    p.querySelector('[data-no]').onclick = () => answer(false); p.querySelector('[data-yes]').onclick = () => vxPin(`Guarantee ${etb(g.amount)} for ${g.from}`, () => answer(true));
  }
  function given(g) {
    const p = vxPanel('Step back', `<p class="vxi-p">You no longer guarantee ${etb(g.amount)} for ${esc(g.from)}. ${esc(g.from)} gets a message.</p><p class="vxi-err" role="alert"></p><div class="vxg-two"><button type="button" class="vxi-btn" data-x>Keep it</button><button type="button" class="vxr-pay" data-yes>Step back</button></div>`);
    p.querySelector('[data-yes]').onclick = async () => { try { await rpc('withdraw_guarantee', { p_id: g.id }); p.remove(); openGuarantorModal(); } catch (e) { err(p, A.words(e)); } };
  }

  /* ---------- the window of the design ---------- */
  const open0 = window.openGuarantorModal, stage = document.querySelector('#modalGuarantor .sacco-drawer-sheet'); stage.style.maxHeight = '88%'; stage.style.overflowY = 'auto';
  window.openGuarantorModal = async () => {
    try { await load(); } catch (e) { return fail(e); } if (!s) return;
    $('guarLimit').textContent = etb(s.room); $('guarActive').textContent = `${s.given.length} Member${s.given.length === 1 ? '' : 's'}`; $('guarHeld').textContent = etb(s.held);
    const wait = s.loans.filter(l => l.open);
    $('guarBox').innerHTML = (s.asked.length ? `<div class="vxg-h">Questions to you</div>${s.asked.map((g, i) => `<div class="vxi-row"><div><b style="display:block;text-align:left">${esc(g.from)}</b><span>Asks you to guarantee ${etb(g.amount)}</span></div><button type="button" class="vxi-btn" data-q="${i}">Answer</button></div>`).join('')}` : '')
      + (s.given.length ? `<div class="vxg-h">You guarantee</div>${s.given.map((g, i) => `<div class="vxi-row"><div><b style="display:block;text-align:left">${esc(g.from)}</b><span>${g.started ? `${etb(g.left)} until the loan is repaid${Number(g.taken) ? `. ${etb(g.taken)} was used` : ''}` : `${etb(g.amount)}, the loan is not approved yet`}</span>${g.plan ? `<span style="display:block;color:#E5484D">The loan is not repaid. ${etb(g.plan.amount)} can be taken from ${new Date(g.plan.from + 'T00:00:00+03:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })} on</span>` : ''}</div>${g.back ? `<button type="button" class="vxi-btn" data-g="${i}">Step back</button>` : ''}</div>`).join('')}` : '')
      + (s.loans.length ? `<div class="vxg-h">Your loans</div>${s.loans.map(l => `<div class="vxi-row"><div><b style="display:block;text-align:left">${esc(l.product)}</b><span>${etb(l.cover)} of ${etb(l.amount)} is covered</span>${l.list.filter(g => g.recovery).map(g => `<span style="display:block;color:#E5484D">${g.recovery.status === 'Done' ? `${esc(g.name)} was sold to pay this loan` : g.recovery.status === 'Approved' ? `The loan is not repaid. ${esc(g.name)} can now be sold by Vertex staff. Pay the loan to keep it` : `The loan is not repaid. ${esc(g.name)} can be used for it from ${new Date(g.recovery.from + 'T00:00:00+03:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })} on`}</span>`).join('')}</div><button type="button" class="vxi-btn" data-l="${l.id}">${l.open && l.cover < l.amount ? 'Add' : 'See'}</button></div>`).join('')}` : '');
    $('guarBox').onclick = e => {
      const b = e.target.closest('button'); if (!b) return; closeGuarantorModal();
      if (b.dataset.q) question(s.asked[+b.dataset.q]); else if (b.dataset.g) given(s.given[+b.dataset.g]); else if (b.dataset.l) loan(b.dataset.l);
    };
    $('guarAsk').hidden = !s.on;
    $('guarAsk').onclick = () => { closeGuarantorModal(); const l = wait.find(x => x.cover < x.amount); if (!l) return vxHome.tell('Ask a guarantor', wait.length ? 'Your loan is already covered.' : 'Apply for a loan first. Then you can ask another member to guarantee it.'); askMember(l, l.amount - l.cover); };
    window.closeAppsModal?.(); open0();
  };
  window.vxLoanGuarantee = loan;
})();
