// Windows of the design whose service opens later: scan, instant credit, Win & Earn, transfers to a member, guarantors, fingerprint.
// They open and react as designed. The last button never moves money: it says that the service is not open yet.
// When a service is built, replace its "later" line here. Load after customer-home.js.
(function(){
  'use strict';
  var $=function(id){return document.getElementById(id)}, A=window.vxApp;
  function later(what){vxHome.later(what)}
  function sheet(title,body,btn){
    var d=document.createElement('div');
    d.className='sacco-drawer-backdrop vxp';
    d.innerHTML='<div class="sacco-drawer-sheet"><div class="sacco-drawer-handle"></div><div class="sacco-drawer-title-row"><span class="sacco-drawer-title">'+title+'</span><button type="button" class="sheet-circle-btn" aria-label="Close">✕</button></div>'+body+'<div class="vxp-err" role="alert"></div><button type="button" class="vxp-go">'+btn+'</button></div>';
    document.getElementById("modalReceipt").parentElement.appendChild(d);
    d.close=function(){d.remove()};
    d.querySelector('.sheet-circle-btn').onclick=d.close;
    d.onclick=function(e){if(e.target===d)d.close()};
    d.addEventListener('keydown',function(e){if(e.key==='Enter')d.querySelector('.vxp-go').click()});
    requestAnimationFrame(function(){d.classList.add('active')});
    return d;
  }
  function sendMoney(name){
    var MEMBERS=[['Aster Bekele','VTX0018852','1000100018852','Bole Main'],['Dawit Alemu','VTX0018867','1000100018867','Kazanchis'],['Hana Girma','VTX0018903','1000100018903','Piassa'],['Kebede Tadesse','VTX0018915','1000100018915','Megenagna'],['Abel Kassa','VTX0018930','1000100018930','Mexico Square'],['Blen Mekonnen','VTX0018944','1000100018944','Bole Main']];
    var d=sheet('Transfer','<input class="vxp-to" placeholder="Name, member ID or account number" aria-label="Recipient" autocomplete="off"><vxt-found aria-live="polite"></vxt-found><input class="vxp-amt" inputmode="numeric" maxlength="9" placeholder="Amount (ETB)" aria-label="Amount"><p class="vxp-sum"></p>','Transfer');
    d.classList.add('vxt');
    var to=d.querySelector('.vxp-to'), am=d.querySelector('.vxp-amt'), err=d.querySelector('.vxp-err'), found=d.querySelector('vxt-found'), go=d.querySelector('.vxp-go'), picked=null;
    var bal=appState.dashboard.savingsBalance;
    d.querySelector('.vxp-sum').textContent='Available: ETB '+bal.toLocaleString();
    function node(tag,text){var e=document.createElement(tag);if(text)e.textContent=text;return e}
    function avatar(m){
      var first=m[0].split(' ')[0], src='';
      document.querySelectorAll('#vxQuick .vx-person').forEach(function(p){var n=p.querySelector('.vx-name'),i=p.querySelector('img');if(i&&n&&n.textContent===first)src=i.src});
      var a=node('vxt-av',src?'':m[0].split(' ').map(function(w){return w[0]}).join(''));
      if(src){var i=node('img');i.src=src;i.alt='';a.appendChild(i)}
      return a;
    }
    function card(m,selected){
      var c=node('vxt-card'), info=node('vxt-info');
      info.appendChild(node('vxt-name',m[0]));
      info.appendChild(node('vxt-meta',m[1]+', '+m[3]));
      info.appendChild(node('vxt-meta','Account '+m[2]));
      c.appendChild(avatar(m)); c.appendChild(info); c.appendChild(node('vxt-tag',selected?'✓':'Select'));
      c.tabIndex=0; c.setAttribute('role','button');
      c.setAttribute('aria-label',(selected?'Change recipient ':'Select ')+m[0]);
      if(selected)c.className='on';
      c.onclick=function(){if(selected){picked=null;to.value='';show([]);to.focus()}else pick(m);check()};
      c.onkeydown=function(e){if(e.key==='Enter'||e.key===' '){e.preventDefault();e.stopPropagation();c.onclick()}};
      return c;
    }
    function show(list){found.textContent='';list.forEach(function(m){found.appendChild(card(m,false))})}
    function pick(m){picked=m;to.value=m[0];found.textContent='';found.appendChild(card(m,true));check()}
    function search(){
      var q=to.value.trim().toLowerCase(), digits=q.replace(/\s/g,'');
      picked=null; show([]);
      if(q.length<2){check();return}
      var exact=MEMBERS.filter(function(m){return m[1].toLowerCase()===digits||m[2]===digits||m[0].toLowerCase()===q})[0];
      if(exact){pick(exact);return}
      var list=MEMBERS.filter(function(m){
        if(/^\d+$/.test(digits)) return digits.length>=4&&(m[2].indexOf(digits)===0||m[1].slice(3).indexOf(digits)>-1);
        return m[1].toLowerCase().indexOf(digits)===0||(' '+m[0].toLowerCase()).indexOf(' '+q)>-1;
      }).slice(0,3);
      if(list.length)show(list); else found.appendChild(node('vxt-none','No member found. Check the name, ID or account number.'));
      check();
    }
    function check(){
      var v=parseInt(am.value,10)||0;
      err.textContent=v>bal?'Not enough savings balance.':'';
      go.disabled=!(picked&&v>0&&v<=bal);
    }
    to.oninput=search;
    am.oninput=function(){am.value=am.value.replace(/\D/g,'');check()};
    go.onclick=function(){
      var v=parseInt(am.value,10)||0;
      if(!picked||v<=0||v>bal) return;
      d.close(); later('Sending money to another member');
    };
    check();
    var preset=name&&MEMBERS.filter(function(m){return m[0].split(' ')[0]===name})[0];
    if(preset)pick(preset);
  }
  window.openTransferModal=function(){sendMoney('')};
  document.addEventListener('click',function(e){
    var b=e.target.closest&&e.target.closest('#vxQuick .vx-person'); if(!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    var n=b.querySelector('.vx-name'); sendMoney(b.querySelector('.vx-av.new')||!n?'':n.textContent);
  },true);

  window.simulateQRScan=function(){closeScanModal();later('Scan and pay')};
  window.executeLoanDisbursement=function(){closeLoanModal();later('Instant credit')};
  window.redeemPromoCoupon=function(){
    var m=$('couponRedeemMsg'), v=$('redeemCouponInput').value.trim(); m.style.display='block'; m.style.color=v.length<4?'#DC2626':'';
    m.textContent=v.length<4?'Please enter a valid coupon code.':'Codes can be used when Win & Earn opens.';
  };
  window.withdrawAffiliateCommissions=function(){showToast('No rewards to move yet')};
  function copy(t,msg){try{navigator.clipboard.writeText(t).then(function(){showToast(msg)},function(){showToast(t)})}catch(e){showToast(t)}}
  var code=function(){return $('myCouponCode').textContent.trim()}, link=function(){return location.origin+location.pathname};
  window.copyAffiliateCoupon=function(){copy(code(),'Code '+code()+' copied')};
  window.copyInviteLink=function(){copy(link(),'Link copied')};
  window.shareAffiliateLink=function(){if(navigator.share)navigator.share({title:'Vertex SACCO',text:'Join me at Vertex SACCO. My code: '+code(),url:link()}).catch(function(){});else copyInviteLink()};

  // The window opens, but nobody is let in without the password.
  window.triggerFingerprintAuth=function(){
    $('phoneStage').appendChild($('modalBiometricPrompt'));
    $('bioUserName').textContent=($('loginName').textContent||'').trim(); $('bioScannerStage').className='bio-scanner-stage scanning'; $('bioStatusMsg').className='bio-status-msg';
    $('bioStatusMsg').textContent='Fingerprint sign-in is not open yet. Use your password.'; $('bioSuccessCheck').style.display='none'; $('bioFpIcon').style.display='block'; $('modalBiometricPrompt').classList.add('active');
  };
  window.closeFingerprintAuth=function(){$('modalBiometricPrompt').classList.remove('active')};
})();
