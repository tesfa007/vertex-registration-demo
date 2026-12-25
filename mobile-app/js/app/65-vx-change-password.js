/* The old password is checked by signing in with it again, then the new one is saved. */
function openChangePassword(){
  if(document.getElementById('profEditSheet'))return;
  const sh=document.createElement('div');sh.id='profEditSheet';sh.className='vxpw';
  sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);z-index:260;display:flex;align-items:flex-end';
  const eye='<svg viewBox="0 0 24 24" aria-hidden="true"><path class="o" d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle class="o" cx="12" cy="12" r="3"/><path class="x" d="M4 4l16 16"/></svg>';
  const field=(id,label,auto,extra)=>'<div class="pw-field" data-f="'+id+'"><div class="pw-box"><label class="vxe-f"><span>'+label+'</span><input id="'+id+'" type="password" autocomplete="'+auto+'" aria-describedby="'+id+'Err"></label><button type="button" class="pw-eye" aria-label="Show password" aria-pressed="false">'+eye+'</button></div>'+(extra||'')+'<p class="pw-err" id="'+id+'Err" role="alert"></p></div>';
  sh.innerHTML='<form class="vxe" novalidate><div class="vxe-top"><b>Change password</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body"><div class="vxe-group">'+
    field('pwOld','Current password','current-password')+
    field('pwNew','New password','new-password','<div class="pw-meter" data-level="0"><i></i><i></i><i></i><em>8 characters or more</em></div>')+
    field('pwAgain','Confirm new password','new-password')+
    '</div></div><div class="vxe-foot"><button type="submit" id="pfSave"><span class="pw-label">Update password</span></button></div>'+
    '<div class="pw-done" role="status" hidden><svg viewBox="0 0 80 80" aria-hidden="true"><circle cx="40" cy="40" r="34"/><path d="M25 41l10 10 21-22"/></svg><b>Password changed</b></div></form>';
  (document.getElementById('phoneStage')||document.body).appendChild(sh);
  const $=q=>sh.querySelector(q),val=id=>$('#'+id).value,meter=$('.pw-meter'),btn=$('#pfSave');
  let busy=false;
  const close=()=>{sh.classList.add('out');setTimeout(()=>sh.remove(),220)};
  $('.vxr-close').onclick=close;
  sh.onclick=e=>{if(e.target===sh&&!busy)close()};
  sh.onkeydown=e=>{if(e.key==='Escape'&&!busy)close()};
  sh.querySelectorAll('.pw-eye').forEach(b=>b.onclick=()=>{
    const i=b.parentElement.querySelector('input'),show=i.type==='password';
    i.type=show?'text':'password';b.setAttribute('aria-pressed',show);b.setAttribute('aria-label',show?'Hide password':'Show password');
  });
  const clear=id=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');f.querySelector('.pw-err').textContent=''};
  const fail=(id,msg)=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');void f.offsetWidth; /* restart the shake */
    f.classList.add('bad');f.querySelector('.pw-err').textContent=msg;$('#'+id).focus();if(navigator.vibrate)try{navigator.vibrate(60)}catch(e){}};
  sh.addEventListener('input',e=>{
    clear(e.target.id);
    const p=val('pwNew');
    const level=!p?0:p.length<8?1:(p.length>=10&&/\d/.test(p)&&/[^\da-z]/.test(p))?3:2;
    meter.dataset.level=level;
    meter.querySelector('em').textContent=['8 characters or more','Too short','Good','Strong'][level];
    $('[data-f="pwAgain"]').classList.toggle('ok',p.length>=8&&p===val('pwAgain'));
  });
  $('form').onsubmit=e=>{
    e.preventDefault();if(busy)return;
    ['pwOld','pwNew','pwAgain'].forEach(clear);
    const old=val('pwOld'),next=val('pwNew');
    if(!old)return fail('pwOld','Enter your current password.');
    if(next.length<8)return fail('pwNew','Use 8 characters or more.');
    if(next===old)return fail('pwNew','Choose a password different from the current one.');
    if(next!==val('pwAgain'))return fail('pwAgain','The passwords do not match.');
    busy=true;btn.classList.add('loading');btn.setAttribute('aria-busy','true');
    (async()=>{
      try{
        const sb=vxApp.sb();
        const a=await sb.auth.signInWithPassword({email:vxApp.data.email,password:old});
        if(a.error){if(a.error.code!=='invalid_credentials')throw a.error;return fail('pwOld','Current password is incorrect.')}
        await vxApp.run(sb.auth.updateUser({password:next}));
        $('.pw-done').hidden=false;setTimeout(close,1500);
      }catch(x){fail('pwNew',vxApp.words(x))}
      finally{busy=false;btn.classList.remove('loading');btn.removeAttribute('aria-busy')}
    })();
  };
  $('#pwOld').focus({preventScroll:true});
}
