(function(){
const modal=document.getElementById('modalAiAssistant'),thread=document.getElementById('aiChatThread'),input=document.getElementById('aiChatInput');
if(!modal||!thread||!input)return;
const form=input.closest('form'),plus=form&&form.querySelector('.ai-input-sparkle');
let replyTimer=0,moodTimer=0,urls=[];

function mood(name,hold){
  clearTimeout(moodTimer);
  if(window.Tebta)Tebta.setState(name);
  if(hold)moodTimer=setTimeout(()=>mood('idle'),hold);
}
const etb=v=>'ETB '+Number(v).toLocaleString('en-US',{maximumFractionDigits:2});
const action=(label,call)=>'<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();'+call+'" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">'+label+' →</button>';

/* Rule-based answers from the member's live figures. First match wins. Returns [mood, html]. */
function answer(q){
  const d=appState.dashboard,s=q.toLowerCase(),has=r=>r.test(s);
  const amount=Number((s.replace(/,/g,'').match(/\b\d{3,7}\b/)||[])[0])||0;
  const months=Number((s.match(/(\d{1,3})\s*(months?|mo)\b/)||[])[1])||0;
  if(has(/\b(stolen|fraud|scam|hacked|wrong|failed|fail|error|problem|missing|lost|complain\w*|not (working|received))\b/))
    return ['error','I’m sorry about that. Please don’t share your PIN with anyone. Take your transaction reference to your branch so staff can check it.'];
  if(has(/^(hi|hello|hey|selam|salam|good (morning|afternoon|evening))\b|ሰላም/))
    return ['happy','Hi Selam! Ask me about your balance, a loan, savings or your recent activity.'];
  if(has(/\b(thanks?|thank you|great|awesome|nice|good job|love)\b|አመሰግናለሁ/))
    return ['success','You’re welcome! Anything else I can do?'];
  if(has(/\b(balance|how much (do|money)|my account)\b/))
    return ['happy','Savings: <b>'+etb(d.savingsBalance)+'</b><br>Shares: <b>'+d.sharesCount+'</b><br>Loan limit: <b>'+etb(d.loanLimit)+'</b>'];
  if(has(/\b(transactions?|history|recent|activity|statement)\b/)){
    const list=d.transactions.slice(0,3);
    if(!list.length)return ['idle','You have no transactions yet.'];
    return ['happy','Your latest activity:<br>'+list.map(t=>'• '+escapeHtml(t.title)+': <b>'+(t.positive?'+':'-')+etb(t.amount)+'</b>').join('<br>')];
  }
  if(has(/\b(loan|borrow|credit|limit)\b/)){
    const open=action('Explore loan types','openLoanCatalogModal()');
    if(amount>d.loanLimit)return ['error',etb(amount)+' is above your pre-approved limit of <b>'+etb(d.loanLimit)+'</b>.'+open];
    if(amount){
      const n=months||12,r=.095/12,pay=amount*r/(1-Math.pow(1+r,-n));
      return ['success',etb(amount)+' is within your limit. Over '+n+' months at 9.5% a year that is about <b>'+etb(pay)+' a month</b>. This is an estimate.'+open];
    }
    return ['happy','Your pre-approved limit is <b>'+etb(d.loanLimit)+'</b> at 9.5% a year. Try “loan 2000 for 6 months”.'+open];
  }
  if(has(/\b(win|bonus|affiliate|invite|coupon|referr?al)\b/))
    return ['success','Share your code <b>VTX-WIN8841</b>. You earn ETB 100 when someone registers and ETB 500+ when they fund their savings.'+action('Open Win &amp; Earn','openWinAndEarnModal()')];
  if(has(/\b(dividends?|shares?)\b/))
    return ['happy','You own <b>'+d.sharesCount+'</b> share(s). At the projected 12% that is about <b>'+etb(d.sharesCount*120)+' a year</b>.'+action('Manage shares','openDividendModal()')];
  if(has(/\b(deposit|top ?up|pay|payment|telebirr|cbe|chapa|gateway)\b/))
    return ['happy','You can deposit with Telebirr, CBE Birr, Awash Birr, Amole or Chapa.'+action('Make a deposit','openDepositModal(\'savings\')')];
  if(has(/\b(sav\w*|interest|yield)\b/))
    return ['happy','Regular Savings earn 8.5% a year. Kids Future Savings earns 9.5% and Voluntary Flexible 7.5%.'+action('View savings plans','openSavingsAccountsModal()')];
  if(has(/\b(rank|level|tier|prestige|diamond)\b/))
    return ['success','You are at Level 4, Emerald Tier, with 2,850 of 3,500 XP. Diamond Tier is 650 XP away.'+action('View ranking',"switchDashTab('profile');switchProfileTab('ranking')")];
  if(has(/\b(help|what can you|how (does|do) .*work)\b/))
    return ['happy','I can show your balance and recent activity, estimate loan payments, and explain savings, shares and rewards.'];
  return ['error','I don’t know that one yet. Try “balance”, “loan 2000 for 6 months” or “recent transactions”.'];
}

function bubble(who,fill){
  const msg=document.createElement('div');msg.className='ai-msg '+who;
  const body=document.createElement('div');body.className='ai-msg-bubble';fill(body);
  const time=document.createElement('span');time.className='ai-msg-time';time.textContent='Just now';
  msg.append(body,time);thread.appendChild(msg);thread.scrollTop=thread.scrollHeight;
  return msg;
}
function dropTyping(){const t=document.getElementById('aiTypingIndicator');if(t)t.remove()}
function reply(make){
  clearTimeout(replyTimer);dropTyping();
  bubble('bot',b=>{b.classList.add('ai-typing-bubble');b.innerHTML='<span class="ai-typing-dot"></span>'.repeat(3)}).id='aiTypingIndicator';
  mood('thinking');
  replyTimer=setTimeout(()=>{
    dropTyping();
    const [face,html]=make();
    bubble('bot',b=>{b.innerHTML=html});
    mood(face,3500);
  },1100);
}
window.submitAiChat=function(){
  const q=input.value.trim();
  if(!q)return;
  input.value='';
  bubble('user',b=>{b.textContent=q});
  reply(()=>answer(q));
};

if(!plus)return;
plus.classList.add('tebta-plus');plus.title='Attach or clear';
plus.setAttribute('role','button');plus.setAttribute('tabindex','0');plus.setAttribute('aria-label','Attach or clear chat');plus.setAttribute('aria-expanded','false');
plus.innerHTML='<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#33C759" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>';
const menu=document.createElement('div');menu.className='tebta-menu';menu.hidden=true;
form.parentNode.insertBefore(menu,form);
const toggle=open=>{menu.hidden=!open;plus.setAttribute('aria-expanded',String(open))};
plus.onclick=()=>toggle(menu.hidden);
plus.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();toggle(menu.hidden)}};

function item(label,run){
  const b=document.createElement('button');b.type='button';b.textContent=label;
  b.onclick=()=>{toggle(false);run()};menu.appendChild(b);
}
function picker(label,accept,capture){
  const f=document.createElement('input');f.type='file';f.hidden=true;
  if(accept)f.accept=accept;if(capture)f.setAttribute('capture',capture);
  menu.after(f);
  f.onchange=()=>{const file=f.files[0];f.value='';if(file)attach(file)};
  item(label,()=>f.click());
}
function attach(file){
  const image=/^image\//.test(file.type);
  bubble('user',b=>{
    if(image){
      const img=document.createElement('img');img.className='tebta-thumb';img.alt=file.name;
      img.src=URL.createObjectURL(file);urls.push(img.src);
      img.onload=()=>{thread.scrollTop=thread.scrollHeight};
      b.appendChild(img);
    }else b.textContent='📎 '+file.name+' ('+Math.max(1,Math.round(file.size/1024))+' KB)';
  });
  reply(()=>['happy','I’ve added your '+(image?'photo':'file')+' to this chat. I can’t read it yet, and it hasn’t been uploaded or sent to anyone.']);
}
function clearChat(){
  clearTimeout(replyTimer);
  while(thread.children.length>1)thread.lastElementChild.remove(); /* keep the opening summary */
  urls.forEach(u=>URL.revokeObjectURL(u));urls=[];
  input.value='';mood('success',2500);
}
picker('Take photo','image/*','environment');
picker('Upload image','image/*');
picker('Upload file');
item('Clear chat',clearChat);
new MutationObserver(()=>{if(!modal.classList.contains('active')){toggle(false);mood('idle')}}).observe(modal,{attributes:true,attributeFilter:['class']});
})();
