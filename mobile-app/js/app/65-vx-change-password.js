/* The database checks the current PIN and saves the new one. */
function openChangePassword(){
  if(document.getElementById('profEditSheet'))return;
  const sh=document.createElement('div');sh.id='profEditSheet';sh.className='vxpw';
  sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);z-index:260;display:flex;align-items:flex-end';
  const eye='<svg viewBox="0 0 24 24" aria-hidden="true"><path class="o" d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle class="o" cx="12" cy="12" r="3"/><path class="x" d="M4 4l16 16"/></svg>';
  const field=(id,label,auto,extra)=>'<div class="pw-field" data-f="'+id+'"><div class="pw-box"><label class="vxe-f"><span>'+label+'</span><input id="'+id+'" type="password" inputmode="numeric" maxlength="6" autocomplete="'+auto+'" aria-describedby="'+id+'Err"></label><button type="button" class="pw-eye" aria-label="Show PIN" aria-pressed="false">'+eye+'</button></div>'+(extra||'')+'<p class="pw-err" id="'+id+'Err" role="alert"></p></div>';
  sh.innerHTML='<form class="vxe" novalidate><div class="vxe-top"><b>Change PIN</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body"><div class="vxe-group">'+
    field('pwOld','Current PIN','off')+
    field('pwNew','New PIN','off')+
    field('pwAgain','Same PIN again','off')+
    '</div></div><div class="vxe-foot"><button type="submit" id="pfSave"><span class="pw-label">Update PIN</span></button></div>'+
    '<div class="pw-done" role="status" hidden><svg viewBox="0 0 80 80" aria-hidden="true"><circle cx="40" cy="40" r="34"/><path d="M25 41l10 10 21-22"/></svg><b>PIN changed</b></div></form>';
  (document.getElementById('phoneStage')||document.body).appendChild(sh);
  const $=q=>sh.querySelector(q),val=id=>$('#'+id).value,btn=$('#pfSave');
  let busy=false;
  const close=()=>{sh.classList.add('out');setTimeout(()=>sh.remove(),220)};
  $('.vxr-close').onclick=close;
  sh.onclick=e=>{if(e.target===sh&&!busy)close()};
  sh.onkeydown=e=>{if(e.key==='Escape'&&!busy)close()};
  sh.querySelectorAll('.pw-eye').forEach(b=>b.onclick=()=>{
    const i=b.parentElement.querySelector('input'),show=i.type==='password';
    i.type=show?'text':'password';b.setAttribute('aria-pressed',show);b.setAttribute('aria-label',show?'Hide PIN':'Show PIN');
  });
  const clear=id=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');f.querySelector('.pw-err').textContent=''};
  const fail=(id,msg)=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');void f.offsetWidth; /* restart the shake */
    f.classList.add('bad');f.querySelector('.pw-err').textContent=msg;$('#'+id).focus();if(navigator.vibrate)try{navigator.vibrate(60)}catch(e){}};
  sh.addEventListener('input',e=>{
    clear(e.target.id);e.target.value=e.target.value.replace(/\D/g,'');
    const p=val('pwNew');$('[data-f="pwAgain"]').classList.toggle('ok',p.length===6&&p===val('pwAgain'));
  });
  $('form').onsubmit=e=>{
    e.preventDefault();if(busy)return;
    ['pwOld','pwNew','pwAgain'].forEach(clear);
    const old=val('pwOld'),next=val('pwNew');
    if(!old)return fail('pwOld','Enter your current PIN.');
    if(next.length<6)return fail('pwNew','Use 6 digits.');
    if(next===old)return fail('pwNew','Choose a PIN different from the current one.');
    if(next!==val('pwAgain'))return fail('pwAgain','The PINs do not match.');
    busy=true;btn.classList.add('loading');btn.setAttribute('aria-busy','true');
    (async()=>{
      try{
        const r=await vxAccount.savePin(next,old);if(!r.ok)return fail(r.field==='old'?'pwOld':'pwNew',r.error);
        $('.pw-done').hidden=false;setTimeout(close,1500);
      }catch(x){fail('pwNew',vxApp.words(x))}
      finally{busy=false;btn.classList.remove('loading');btn.removeAttribute('aria-busy')}
    })();
  };
  $('#pwOld').focus({preventScroll:true});
}
