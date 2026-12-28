// Windows of the design whose service opens later: scan, Win & Earn, guarantors, fingerprint.
// They open and react as designed. The last button never moves money: it says that the service is not open yet.
// When a service is built, replace its "later" line here. Load after customer-home.js.
(function(){
  'use strict';
  var $=function(id){return document.getElementById(id)}, A=window.vxApp;
  function later(what){vxHome.later(what)}

  window.simulateQRScan=function(){closeScanModal();later('Scan and pay')};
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
