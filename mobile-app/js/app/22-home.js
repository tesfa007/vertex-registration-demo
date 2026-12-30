/* Photo and cover of the profile. The photo is kept in the database (my_picture, save_my_picture), so it is the same on every
   phone; this phone keeps a copy. The cover stays on this phone. Other details are changed by the branch. */
(function(){
  var KEY='',data={},fetched='';
  function store(){try{localStorage.setItem(KEY,JSON.stringify(data));return true}catch(e){return false}}
  function $(id){return document.getElementById(id)}
  function apply(){
    var cover=document.querySelector('#profTabContent_profile .vxp-cover'),stage=$('phoneStage');
    if(cover){cover.classList.toggle('has-cover',!!data.cover);if(data.cover)cover.style.setProperty('background-image','url("'+data.cover+'")','important');else cover.style.removeProperty('background-image')}
    document.querySelectorAll('.pf-avatar,.sacco-user-avatar').forEach(function(el){
      el.classList.toggle('has-photo',!!data.photo);if(data.photo)el.style.setProperty('--photo','url("'+data.photo+'")');else el.style.removeProperty('--photo')});
    if(data.photo)stage.style.setProperty('--vx-photo','url("'+data.photo+'")');else stage.style.removeProperty('--vx-photo');
  }
  window.vxLook=function(number){
    KEY='vx-look-'+number;data={};try{data=JSON.parse(localStorage.getItem(KEY))||{}}catch(e){}
    if(!/^data:image\//.test(data.photo||''))delete data.photo;if(!/^data:image\//.test(data.cover||''))delete data.cover;
    apply();if(data.photo&&window.vxAccount)vxAccount.face(data.photo,true);
    if(fetched===number)return;fetched=number;
    // A photo chosen before it was kept in the database is sent there once.
    vxApp.rpc('my_picture').then(function(p){if(KEY!=='vx-look-'+number)return;if(p){if(p!==data.photo){data.photo=p;store();apply()}vxAccount.face(p,true)}else if(data.photo)return vxApp.rpc('save_my_picture',{p_photo:data.photo})}).catch(function(){fetched=''});
  };
  function read(file,done,draw){
    if(!file)return;var img=new Image(),url=URL.createObjectURL(file);
    img.onload=function(){var c=document.createElement('canvas');draw(c,img);done(c.toDataURL('image/jpeg',.82));URL.revokeObjectURL(url)};
    img.onerror=function(){URL.revokeObjectURL(url);showToast('That file is not a readable image')};
    img.src=url;
  }
  window.openProfileEdit=function(){
    if($('profEditSheet')||!KEY)return;
    var photo=data.photo||'',cover=data.cover||'',sh=document.createElement('div');sh.id='profEditSheet';
    sh.style.cssText='position:absolute;inset:0;background:rgba(0,0,0,.55);backdrop-filter:none;z-index:260;display:flex;align-items:flex-end';
    sh.innerHTML='<div class="vxe"><div class="vxe-top"><b>Edit profile</b><button type="button" class="vxr-close" aria-label="Close">&#10005;</button></div><div class="vxe-body">'+
      '<label class="vxe-cover" id="pfCoverPreview"><em>Change cover</em><input type="file" id="pfCover" accept="image/*"></label>'+
      '<label class="vxe-photo"><span id="pfPreview"></span><em>Change photo</em><input type="file" id="pfFile" accept="image/*"></label>'+
      '<h4>Name, phone, nominee and other details</h4><div class="vxe-group"><p style="margin:0;font-size:13px;line-height:1.5">Your branch changes these after it checks your ID.</p><button type="button" class="vx-add" id="pfAsk" style="margin-top:10px">Write to my branch</button></div>'+
      '</div><div class="vxe-foot"><button type="button" id="pfSave">Save changes</button></div></div>';
    $('phoneStage').appendChild(sh);
    function preview(){if(photo)$('pfPreview').style.backgroundImage='url("'+photo+'")';if(cover)$('pfCoverPreview').style.backgroundImage='url("'+cover+'")'}
    preview();
    $('pfCover').onchange=function(){read(this.files[0],function(v){cover=v;preview()},function(c,img){var r=Math.min(1,900/img.width);c.width=img.width*r;c.height=img.height*r;c.getContext('2d').drawImage(img,0,0,c.width,c.height)})};
    $('pfFile').onchange=function(){read(this.files[0],function(v){photo=v;preview()},function(c,img){var m=Math.min(img.width,img.height);c.width=c.height=320;c.getContext('2d').drawImage(img,(img.width-m)/2,(img.height-m)/2,m,m,0,0,320,320)})};
    sh.querySelector('.vxr-close').onclick=function(){sh.remove()};
    $('pfAsk').onclick=function(){sh.remove();vxOpenChat()};
    $('pfSave').onclick=function(){
      var btn=this,done=function(){data={photo:photo||undefined,cover:cover||undefined};var kept=store();if(photo)vxAccount.face(photo,true);apply();sh.remove();showToast(kept?'Profile updated':'Saved, but this phone has no room to keep the cover')};
      if(!photo||photo===data.photo)return done();
      btn.disabled=true;vxApp.rpc('save_my_picture',{p_photo:photo}).then(done,function(e){btn.disabled=false;showToast(vxApp.words(e))});
    };
  };
  document.addEventListener('click',function(e){if(e.target.closest&&e.target.closest('.pf-avatar-wrap'))openProfileEdit()});
})();
