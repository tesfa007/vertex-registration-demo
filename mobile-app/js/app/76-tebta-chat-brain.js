(function(){
const modal=document.getElementById('modalAiAssistant'),thread=document.getElementById('aiChatThread'),input=document.getElementById('aiChatInput');
if(!modal||!thread||!input)return;
const form=input.closest('form'),plus=form&&form.querySelector('.ai-input-sparkle');
let moodTimer=0;

function mood(name,hold){
  clearTimeout(moodTimer);
  if(window.Tebta)Tebta.setState(name);
  if(hold)moodTimer=setTimeout(()=>mood('idle'),hold);
}
/* Answers come from modules/shared/js/assistant.js: help about the app and the products, never the member's own data. */
const bot=window.vxAssistant&&vxAssistant.create('customer'),chipBox=document.getElementById('aiChips');
const chips=list=>{chipBox.replaceChildren(...list.map(t=>{const b=document.createElement('button');b.type='button';b.className='ai-chip-pill';b.append(Object.assign(document.createElement('span'),{textContent:t}));b.onclick=()=>{input.value=t;submitAiChat()};return b}))};

function bubble(who,fill){
  const msg=document.createElement('div');msg.className='ai-msg '+who;
  const body=document.createElement('div');body.className='ai-msg-bubble';fill(body);
  const time=document.createElement('span');time.className='ai-msg-time';time.textContent='Just now';
  msg.append(body,time);thread.appendChild(msg);thread.scrollTop=thread.scrollHeight;
  return msg;
}
function dropTyping(){const t=document.getElementById('aiTypingIndicator');if(t)t.remove()}
async function reply(q){
  dropTyping();
  bubble('bot',b=>{b.classList.add('ai-typing-bubble');b.innerHTML='<span class="ai-typing-dot"></span>'.repeat(3)}).id='aiTypingIndicator';
  mood('thinking');
  let text,more=[],face='happy';
  try{const r=await bot.ask(q);text=r.text;more=r.more}catch(x){text=vxApp.words(x);face='error'}
  dropTyping();bubble('bot',b=>{b.style.whiteSpace='pre-line';b.textContent=text});chips(more.length?more:bot.starters);mood(face,3500);
}
const hello=()=>{bubble('bot',b=>{b.style.whiteSpace='pre-line';b.textContent=bot.hello});chips(bot.starters)};
const openWindow=window.openAiAssistantModal;
window.openAiAssistantModal=function(){if(!bot||!vxApp.data)return vxAccount.signIn();openWindow();if(!thread.children.length)hello()};
window.submitAiChat=function(){
  const q=input.value.trim();
  if(!q)return;
  input.value='';
  bubble('user',b=>{b.textContent=q});
  reply(q);
};

if(!plus)return;
plus.classList.add('tebta-plus');plus.title='Clear chat';
plus.setAttribute('role','button');plus.setAttribute('tabindex','0');plus.setAttribute('aria-label','Clear chat');plus.setAttribute('aria-expanded','false');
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
function clearChat(){thread.replaceChildren();input.value='';hello();mood('success',2500)}
item('Clear chat',clearChat);
new MutationObserver(()=>{if(!modal.classList.contains('active')){toggle(false);mood('idle')}}).observe(modal,{attributes:true,attributeFilter:['class']});
})();
