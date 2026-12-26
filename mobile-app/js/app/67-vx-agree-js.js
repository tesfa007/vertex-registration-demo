(function(){
const pane=document.getElementById('paneStepAuthorize'),sig=document.getElementById('sigInput'),err=document.getElementById('sigErr'),btn=pane.querySelector('.btn-sheet-submit');
btn.id='agPay';btn.removeAttribute('onclick');
btn.insertAdjacentHTML('beforebegin','<div class="ag-card"><button type="button" class="ag-tick" role="checkbox" aria-checked="false" aria-label="I have read and agree to the Rules and Privacy Policy"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="2" y="2" width="20" height="20" rx="6"/><path d="M6.500 12.500l4 4 7-8"/></svg></button><div>I have read and agree to the <button type="button" class="ag-link" data-t="0">Rules</button> and <button type="button" class="ag-link" data-t="1">Privacy Policy</button>.</div></div><p class="ag-err" role="alert"></p>');
const card=pane.querySelector('.ag-card'),tick=card.querySelector('.ag-tick'),msg=pane.querySelector('.ag-err');
let ok=false,busy=false;
const dim=()=>btn.classList.toggle('dim',!(ok&&sig.value.trim()));
const set=v=>{ok=v;tick.setAttribute('aria-checked',v);card.classList.toggle('on',v);if(v)msg.textContent='';dim()};
const shake=e=>{e.classList.remove('ag-shake');void e.offsetWidth;e.classList.add('ag-shake')};
tick.onclick=()=>set(!ok);
sig.addEventListener('input',()=>{err.classList.remove('show');dim()});
btn.onclick=()=>{
  if(busy)return;
  const signed=sig.value.trim();
  err.textContent='Type your name to sign.';err.classList.toggle('show',!signed);
  msg.textContent=ok?'':'Please agree to continue.';
  if(!signed)shake(sig.parentElement);
  if(!ok)shake(card);
  if(!signed||!ok){setTimeout(()=>btn.scrollIntoView({block:'nearest'}),50);return}
  busy=true;btn.classList.add('busy');btn.setAttribute('aria-busy','true');
  setTimeout(()=>{busy=false;btn.classList.remove('busy');btn.removeAttribute('aria-busy');if(!pane.hidden&&ok)goToRegistrationPayment()},600);
};
new MutationObserver(dim).observe(pane,{attributes:true});
const first=document.getElementById('paneStepChannel');
new MutationObserver(()=>{if(!first.hidden){set(false);msg.textContent=''}}).observe(first,{attributes:true,attributeFilter:['hidden']});
/* The texts come from the settings of Vertex. Blank lines make sections, and a first line like "1. Membership" is the heading. */
const docs=t=>{const v=String((window.vxTerms||{})[t?'privacy':'rules']||'').trim();return (v||'Please ask your branch for this text before you sign.').split(/\n\s*\n/).map(x=>{const h=x.match(/^\s*(\d+\.\s[^\n]{1,80})\n([\s\S]+)$/);return '<section>'+(h?'<h4>'+vxApp.esc(h[1])+'</h4>':'')+'<p style="white-space:pre-wrap">'+vxApp.esc(h?h[2]:x)+'</p></section>'}).join('')};
function open(t,from){
  if(document.getElementById('profEditSheet'))return;
  const sh=document.createElement('div');sh.id='profEditSheet';sh.className='vxpw vxag';
  sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);z-index:260;display:flex;align-items:flex-end';
  sh.innerHTML='<form class="vxe" novalidate role="dialog" aria-modal="true" aria-label="Rules and Privacy Policy"><div class="vxe-top"><b>Our terms</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="ag-tabs" role="tablist"><button type="button" role="tab">Rules</button><button type="button" role="tab">Privacy Policy</button></div><div class="ag-bar"><i></i></div><div class="vxe-body" tabindex="0" role="tabpanel"></div><div class="vxe-foot"><button type="submit" id="pfSave"><span class="pw-label">I agree</span></button></div></form>';
  document.getElementById('phoneStage').appendChild(sh);
  const body=sh.querySelector('.vxe-body'),bar=sh.querySelector('.ag-bar i'),tabs=[...sh.querySelectorAll('[role=tab]')];
  const prog=()=>{const m=body.scrollHeight-body.clientHeight;bar.style.width=(m>0?body.scrollTop/m*100:100)+'%'};
  const show=i=>{tabs.forEach((b,n)=>b.setAttribute('aria-selected',n===i));body.innerHTML=docs(i);body.scrollTop=0;prog()};
  const close=()=>{sh.classList.add('out');setTimeout(()=>{sh.remove();from.focus({preventScroll:true})},220)};
  tabs.forEach((b,i)=>b.onclick=()=>show(i));body.onscroll=prog;
  sh.querySelector('.vxr-close').onclick=close;
  sh.onclick=e=>{e.stopPropagation();if(e.target===sh)close()};
  sh.onkeydown=e=>{
    if(e.key==='Escape')close();
    if(e.key==='Tab'){const f=[...sh.querySelectorAll('button,[tabindex]')],a=f[0],z=f[f.length-1];
      if(e.shiftKey&&document.activeElement===a){e.preventDefault();z.focus()}else if(!e.shiftKey&&document.activeElement===z){e.preventDefault();a.focus()}}
  };
  sh.querySelector('form').onsubmit=e=>{e.preventDefault();set(true);close()};
  show(t);tabs[t].focus({preventScroll:true});
}
pane.querySelectorAll('.ag-link').forEach(b=>b.onclick=()=>open(+b.dataset.t,b));
dim();
})();
