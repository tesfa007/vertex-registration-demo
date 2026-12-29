/* Settings, Leave Vertex SACCO. The branch decides and pays; the member sees the sum and the answer here. */
async function openLeaveMembership(){
  if(document.getElementById('profEditSheet'))return;
  let d;try{d=await vxApp.rpc('my_exit')}catch(x){return showToast(vxApp.words(x))}
  if(document.getElementById('profEditSheet'))return;
  const esc=vxApp.esc,etb=v=>'ETB '+Number(v||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
  const day=v=>new Date(v.length===10?v+'T12:00:00+03:00':v).toLocaleDateString('en-GB',{timeZone:'Africa/Addis_Ababa',day:'numeric',month:'short',year:'numeric'});
  const sh=document.createElement('div');sh.id='profEditSheet';sh.className='vxpw vxcl vxlv';
  sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);z-index:260;display:flex;align-items:flex-end';
  (document.getElementById('phoneStage')||document.body).appendChild(sh);
  let busy=false;
  const close=()=>{sh.classList.add('out');setTimeout(()=>sh.remove(),220)};
  sh.onclick=e=>{if(e.target===sh&&!busy)close()};
  sh.onkeydown=e=>{if(e.key==='Escape'&&!busy)close()};
  const chips=(name,list)=>'<div class="cl-chips">'+list.map(v=>'<label><input type="radio" name="'+name+'" value="'+esc(v)+'"><span>'+esc(v)+'</span></label>').join('')+'</div>';
  const block=(id,title,body)=>'<div class="pw-field" data-f="'+id+'">'+(title?'<h4>'+title+'</h4>':'')+body+'<p class="pw-err" role="alert"></p></div>';
  const line=(k,v,minus)=>Number(v)?'<div class="lv-line"><span>'+k+'</span><b>'+(minus?'- ':'')+etb(v)+'</b></div>':'';
  const paint=()=>{
    const r=d.request,open=r&&['Waiting','Approved','Paying'].includes(r.status);
    const sum='<div class="cl-sum"><div><b class="cl-name">You get about</b><small class="cl-id">After loans are repaid</small></div><strong>'+etb(d.pays)+'</strong></div>'+
      block('sum','','<div class="lv-lines">'+line('Savings',d.savings)+line('Savings interest',d.interest)+line('Shares ('+Number(d.shares)+')',d.share_amount)+d.loans.map(l=>line('Loan '+esc(l.number),l.owed,1)).join('')+line('Fee',d.fee,1)+'</div>');
    const stops=d.blockers.length?block('stops','To settle first','<ul class="lv-stops">'+d.blockers.map(b=>'<li>'+esc(b)+'.</li>').join('')+'</ul>'):'';
    const state=open?block('state',r.status==='Waiting'?'Your branch is looking at your request':'Your request is approved','<p class="lv-text">'+(r.status==='Waiting'?'You asked on '+day(r.at)+'. The answer comes to your messages.':'The money can be paid from '+day(r.pay_from)+'. Your branch tells you how.')+'</p>'):
      r&&r.status==='Refused'?block('state','Your last request was not approved','<p class="lv-text">'+esc(r.note||'')+'</p>'):'';
    const ask=open?'':block('reason','Why do you want to leave?',chips('reason',['Need the money','Moving away','Not happy with the service','Other']))+
      block('payout','How do you want the money?',chips('payout',d.channels.filter(c=>c!=='Chapa Gateway')))+
      block('note','','<label class="vxe-f"><span class="cl-note-label">Details (optional)</span><textarea id="lvNote" rows="2" maxlength="80"></textarea></label>')+
      block('agree','','<label class="cl-agree"><input type="checkbox" id="lvAgree"><span>My accounts will be closed and my shares paid back'+(d.notice?', '+d.notice+' days after I ask':'')+'.</span></label>');
    const can=open&&r.status!=='Paying';
    sh.innerHTML='<form class="vxe" novalidate><div class="vxe-top"><b>Leave Vertex SACCO</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body"><div class="vxe-group">'+state+sum+stops+ask+'</div></div>'+
      (open&&!can?'':'<div class="vxe-foot"><button type="submit" id="pfSave"><span class="pw-label">'+(can?'I want to stay':'Send request')+'</span></button></div>')+
      '<div class="pw-done" role="status" hidden><svg viewBox="0 0 80 80" aria-hidden="true"><circle cx="40" cy="40" r="34"/><path d="M25 41l10 10 21-22"/></svg><b></b><small></small></div></form>';
    const $=q=>sh.querySelector(q),btn=$('#pfSave');
    $('.vxr-close').onclick=close;
    const clear=f=>{f.classList.remove('bad');f.querySelector('.pw-err').textContent=''};
    const fail=(id,msg)=>{const f=$('[data-f="'+id+'"]');f.classList.remove('bad');void f.offsetWidth;f.classList.add('bad');f.querySelector('.pw-err').textContent=msg;f.scrollIntoView({block:'nearest'});};
    sh.oninput=e=>{const f=e.target.closest('.pw-field');if(f)clear(f);if(e.target.name==='reason')$('.cl-note-label').textContent=e.target.value==='Other'?'Tell us why':'Details (optional)';};
    const send=async(fn,args,title,text,where)=>{
      busy=true;btn.classList.add('loading');btn.setAttribute('aria-busy','true');
      try{await vxApp.rpc(fn,args);$('.pw-done b').textContent=title;$('.pw-done small').textContent=text;$('.pw-done').hidden=false;setTimeout(close,2200);}
      catch(x){busy=false;fail(where,vxApp.words(x));btn.classList.remove('loading');btn.removeAttribute('aria-busy');}
    };
    $('form').onsubmit=e=>{
      e.preventDefault();if(busy)return;sh.querySelectorAll('.pw-field').forEach(clear);
      if(can)return send('take_back_my_exit',{},'You stay a member','Your request is taken back.','state');
      const v=n=>$('input[name="'+n+'"]:checked')?.value,reason=v('reason'),payout=v('payout'),note=$('#lvNote').value.trim();
      if(!reason)return fail('reason','Choose a reason.');
      if(!payout)return fail('payout','Choose how you want the money.');
      if(reason==='Other'&&note.length<5)return fail('note','Write a short reason.');
      if(!$('#lvAgree').checked)return fail('agree','Tick the box to confirm.');
      send('ask_my_exit',{p_reason:reason==='Other'?note:reason+(note?'. '+note:''),p_wish:payout},'Request sent','The answer comes to your messages.','agree');
    };
  };
  paint();
}
