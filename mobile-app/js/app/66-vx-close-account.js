/* The request goes to the branch as a message. Staff close the account. */
function openCloseAccountForm(idx){
  const acc=CUSTOM_SAVING_ACCOUNTS[idx];
  if(!acc||document.getElementById('profEditSheet'))return;
  document.getElementById('manageAccSheet')?.remove();
  const money='ETB '+Number(acc.balance).toLocaleString('en-US',{minimumFractionDigits:2});
  const sh=document.createElement('div');sh.id='profEditSheet';sh.className='vxpw vxcl';
  sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);z-index:260;display:flex;align-items:flex-end';
  const chips=(name,list)=>'<div class="cl-chips">'+list.map(v=>'<label><input type="radio" name="'+name+'" value="'+v+'"><span>'+v+'</span></label>').join('')+'</div>';
  const block=(id,title,body)=>'<div class="pw-field" data-f="'+id+'">'+(title?'<h4>'+title+'</h4>':'')+body+'<p class="pw-err" role="alert"></p></div>';
  sh.innerHTML='<form class="vxe" novalidate><div class="vxe-top"><b>Close account</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body"><div class="vxe-group">'+
    '<div class="cl-sum"><div><b class="cl-name"></b><small class="cl-id"></small></div><strong>'+money+'</strong></div>'+
    block('reason','Reason for closing',chips('reason',['Need the money','Moving funds','Service issue','Other']))+
    block('payout','Send balance to',chips('payout',['Main savings','Telebirr','CBE Birr']))+
    block('note','','<label class="vxe-f"><span class="cl-note-label">Details (optional)</span><textarea id="clNote" rows="2" maxlength="200"></textarea></label>')+
    block('agree','','<label class="cl-agree"><input type="checkbox" id="clAgree"><span>I want this account closed after staff approve it.</span></label>')+
    '</div></div><div class="vxe-foot"><button type="submit" id="pfSave"><span class="pw-label">Send request</span></button></div>'+
    '<div class="pw-done" role="status" hidden><svg viewBox="0 0 80 80" aria-hidden="true"><circle cx="40" cy="40" r="34"/><path d="M25 41l10 10 21-22"/></svg><b>Request sent</b><small></small></div></form>';
  (document.getElementById('phoneStage')||document.body).appendChild(sh);
  const $=q=>sh.querySelector(q),btn=$('#pfSave');
  $('.cl-name').textContent=acc.name;$('.cl-id').textContent=acc.id;
  let busy=false;
  const close=()=>{sh.classList.add('out');setTimeout(()=>sh.remove(),220)};
  $('.vxr-close').onclick=close;
  sh.onclick=e=>{if(e.target===sh&&!busy)close()};
  sh.onkeydown=e=>{if(e.key==='Escape'&&!busy)close()};
  const picked=n=>$('input[name="'+n+'"]:checked')?.value;
  const clear=f=>{f.classList.remove('bad');f.querySelector('.pw-err').textContent=''};
  sh.addEventListener('input',e=>{
    const f=e.target.closest('.pw-field');if(f)clear(f);
    if(e.target.name==='reason')$('.cl-note-label').textContent=e.target.value==='Other'?'Tell us why':'Details (optional)';
  });
  const fail=(id,msg)=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');void f.offsetWidth;f.classList.add('bad');
    f.querySelector('.pw-err').textContent=msg;f.scrollIntoView({block:'nearest'});};
  $('form').onsubmit=e=>{
    e.preventDefault();if(busy)return;
    sh.querySelectorAll('.pw-field').forEach(clear);
    const reason=picked('reason'),payout=picked('payout'),note=$('#clNote').value.trim();
    if(!reason)return fail('reason','Choose a reason.');
    if(!payout)return fail('payout','Choose where to send your balance.');
    if(reason==='Other'&&!note)return fail('note','Write a short reason.');
    if(!$('#clAgree').checked)return fail('agree','Tick the box to confirm.');
    busy=true;btn.classList.add('loading');btn.setAttribute('aria-busy','true');
    (async()=>{
      try{
        await vxApp.rpc('write_to_branch',{p_body:`Please close my account ${acc.name} (${acc.id}). Reason: ${reason}.${note?' '+note+'.':''} Send the balance of ${money} to: ${payout}.`});
        $('.pw-done small').textContent='Your branch answers under Messages.';$('.pw-done').hidden=false;setTimeout(close,2200);
      }catch(x){busy=false;fail('agree',vxApp.words(x))}
      finally{btn.classList.remove('loading');btn.removeAttribute('aria-busy')}
    })();
  };
}
