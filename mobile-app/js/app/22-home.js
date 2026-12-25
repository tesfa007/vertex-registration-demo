/* Photo and cover of the profile. They stay on this phone, separate for each member. Other details are changed by the branch. */
(function(){
  var KEY='',data={};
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
    apply();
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
      data={photo:photo||undefined,cover:cover||undefined};var saved=true;try{localStorage.setItem(KEY,JSON.stringify(data))}catch(e){saved=false}
      apply();sh.remove();showToast(saved?'Profile updated':'Shown now, but the phone has no room to keep it');
    };
  };
  document.addEventListener('click',function(e){if(e.target.closest&&e.target.closest('.pf-avatar-wrap'))openProfileEdit()});
})();
