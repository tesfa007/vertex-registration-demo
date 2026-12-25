(function(){
  var KEY='vtxProfileEdit', data={}, draft='';
  try{data=JSON.parse(localStorage.getItem(KEY))||{}}catch(e){}
  if(data.photo&&data.pv!==2){delete data.photo;try{localStorage.setItem(KEY,JSON.stringify(data))}catch(e){}}
  var FIELDS={name:'profName',location:'profLocation',phone:'profPhone',nominee:'profNominee',branch:'profBranch',email:'profEmail',dob:'profDob',job:'profJob',nomineePhone:'profNomPhone',bio:'profBio'};
  var OPTIONAL=['email','dob','job','nomineePhone','bio'];
  function $(id){return document.getElementById(id)}
  try{if(!data.cover)data.cover=localStorage.getItem('vtxCover')||''}catch(e){}
  function keep(){
    for(var k in FIELDS){var el=$(FIELDS[k]);if(data[k]&&el&&el.textContent!==data[k])el.textContent=data[k]}
    var g=$('dashGreetingName'),first=data.name&&data.name.split(/\s+/)[0];
    if(g&&first&&g.textContent!==first)g.textContent=first;
  }
  ['profName','profPhone','profNominee','profBranch','dashGreetingName'].forEach(function(id){
    if($(id))new MutationObserver(keep).observe($(id),{childList:true,characterData:true,subtree:true})});
  function apply(){
    keep();
    if($('profBio'))$('profBio').hidden=!data.bio;
    var cover=document.querySelector('#profTabContent_profile .vxp-cover');
    if(cover&&data.cover){cover.style.setProperty('background-image','url("'+data.cover+'")','important');cover.classList.add('has-cover')}
    for(var k in FIELDS){if(data[k]&&$(FIELDS[k]))$(FIELDS[k]).textContent=data[k]}
    if(data.photo)document.querySelectorAll('.pf-avatar,.sacco-user-avatar').forEach(function(el){
      el.classList.add('has-photo');el.style.setProperty('--photo','url("'+data.photo+'")')});
    if(data.photo)($('phoneStage')||document.body).style.setProperty('--vx-photo','url("'+data.photo+'")');
  }
  window.openProfileEdit=function(){
    if($('profEditSheet'))return;
    draft=data.photo||'';var coverDraft=data.cover||'';
    var sh=document.createElement('div');sh.id='profEditSheet';
    sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);backdrop-filter:none;z-index:260;display:flex;align-items:flex-end';
    function F(k,l,t,ph){return '<label class="vxe-f"><span>'+l+'</span><input id="pf_'+k+'" type="'+t+'" placeholder="'+(ph||'')+'"></label>'}
    function G(t,h){return '<h4>'+t+'</h4><div class="vxe-group">'+h+'</div>'}
    sh.innerHTML='<div class="vxe"><div class="vxe-top"><b>Edit profile</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body">'+
      '<label class="vxe-cover" id="pfCoverPreview"><em>Change cover</em><input type="file" id="pfCover" accept="image/*"></label>'+
      '<label class="vxe-photo"><span id="pfPreview"></span><em>Change photo</em><input type="file" id="pfFile" accept="image/*"></label>'+
      G('Personal',F('name','Full name','text')+F('dob','Date of birth','date')+F('job','Occupation','text','Add your work')+F('bio','About you','text','One short line'))+
      G('Contact',F('phone','Phone','tel')+F('email','Email','email','name@example.com')+F('location','Location','text'))+
      G('Nominee and branch',F('nominee','Nominee','text')+F('nomineePhone','Nominee phone','tel','+251')+F('branch','Assigned branch','text'))+
      '</div><div class="vxe-foot"><button type="button" id="pfSave">Save changes</button></div></div>';
    ($('phoneStage')||document.body).appendChild(sh);
    for(var k in FIELDS)$('pf_'+k).value=OPTIONAL.indexOf(k)>-1?(data[k]||''):$(FIELDS[k]).textContent.trim();
    function preview(){if(draft)$('pfPreview').style.backgroundImage='url("'+draft+'")'}
    preview();
        function coverPreview(){if(coverDraft)$('pfCoverPreview').style.backgroundImage='url("'+coverDraft+'")'}
    coverPreview();
    $('pfCover').onchange=function(){
      var file=this.files[0];if(!file)return;
      var img=new Image(),url=URL.createObjectURL(file);
      img.onload=function(){
        var r=Math.min(1,900/img.width),c=document.createElement('canvas');c.width=img.width*r;c.height=img.height*r;
        c.getContext('2d').drawImage(img,0,0,c.width,c.height);
        coverDraft=c.toDataURL('image/jpeg',.82);URL.revokeObjectURL(url);coverPreview();
      };
      img.onerror=function(){URL.revokeObjectURL(url);if(window.showToast)showToast('That file is not a readable image')};
      img.src=url;
    };
    sh.querySelector('.vxr-close').onclick=function(){sh.remove()};
    $('pfFile').onchange=function(){
      var file=this.files[0];if(!file)return;
      var img=new Image(),url=URL.createObjectURL(file);
      img.onload=function(){
        var c=document.createElement('canvas'),m=Math.min(img.width,img.height);c.width=c.height=320;
        c.getContext('2d').drawImage(img,(img.width-m)/2,(img.height-m)/2,m,m,0,0,320,320);
        draft=c.toDataURL('image/jpeg',.85);URL.revokeObjectURL(url);preview();
      };
      img.onerror=function(){URL.revokeObjectURL(url);if(window.showToast)showToast('That file is not a readable image')};
      img.src=url;
    };
    $('pfSave').onclick=function(){
      for(var k in FIELDS){var v=$('pf_'+k).value.trim();if(v)data[k]=v;else if(OPTIONAL.indexOf(k)>-1){delete data[k];$(FIELDS[k]).textContent=k==='bio'?'':'Not added'}}
      if(draft){data.photo=draft;data.pv=2}
      if(coverDraft)data.cover=coverDraft;
      var saved=true;try{localStorage.setItem(KEY,JSON.stringify(data))}catch(e){saved=false}
      apply();sh.remove();if(window.showToast)showToast(saved?'Profile updated':'Updated, but it could not be saved');
    };
  };
  apply();
  document.addEventListener('click',function(e){if(e.target.closest&&e.target.closest('.pf-avatar-wrap'))openProfileEdit()});
})();
