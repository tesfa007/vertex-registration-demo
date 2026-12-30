(function(){
  var SRC={w:"assets/app/coin-white.webm",g:"assets/app/coin-green.webm",c:"assets/app/coin-claim.webm"};
  function blob(b){return b}
  try{
    if(window.vxmImgMode){SRC=null;window.vxmClaimSpin=function(){var c=document.querySelector('.vxc.big');c&&window.vxmImgClaim(c)};var hc0=document.querySelector('.hero-coin-container');hc0&&hc0.addEventListener('click',function(){window.vxmImgClaim(document.querySelector('.vxs-coin'))});return}
    var U={w:blob(SRC.w),g:blob(SRC.g),c:blob(SRC.c)};SRC=null;window.vxmU=U;
    var reduce=window.matchMedia&&matchMedia('(prefers-reduced-motion:reduce)').matches;
    function play(v){var p=v.play();p&&p.catch&&p.catch(function(){})}
    [].forEach.call(document.querySelectorAll('.vxc'),function(c,i){
      var w=c.querySelector('video.vw'),g=c.querySelector('video.vg'),k=c.querySelector('video.vc');
      [[w,U.w],[g,U.g],[k,U.c]].forEach(function(p){p[0].src=p[1];p[0].muted=true;p[0].defaultMuted=true});
      w.addEventListener('loadedmetadata',function(){try{if(isFinite(w.duration))w.currentTime=(w.duration*i/3)%w.duration}catch(e){}});
      function rate(){var big=c.classList.contains('big');w.playbackRate=.6;g.playbackRate=1}
      rate();new MutationObserver(rate).observe(c,{attributes:true,attributeFilter:['class']});
      if(reduce){[w,g,k].forEach(function(v){v.addEventListener('loadeddata',function(){v.pause()})})}
      else{[w,g].forEach(function(v){v.addEventListener('canplay',function(){play(v)});play(v)})}
      k.addEventListener('ended',function(){c.classList.remove('vxm-claiming');try{g.currentTime=0}catch(e){}play(g)});
    });
    var sp=document.querySelector('.vxs-coin');
    if(sp){var sg=sp.querySelector('.vg'),sc=sp.querySelector('.vc');sg.src=U.g;sc.src=U.c;sg.muted=sc.muted=true;
      if(!reduce){sg.addEventListener('canplay',function(){play(sg)});play(sg)}
      sc.addEventListener('ended',function(){sp.classList.remove('vxm-claiming');try{sg.currentTime=0}catch(e){}play(sg)});
      var hc=document.querySelector('.hero-coin-container');
      if(hc)hc.addEventListener('click',function(){if(reduce||sp.classList.contains('vxm-claiming'))return;if(window.vxmImgMode)return window.vxmImgClaim(document.querySelector('.vxs-coin'));try{sc.currentTime=0}catch(e){}sp.classList.add('vxm-claiming');play(sc)});
      hc&&(hc.style.pointerEvents='auto');sp.style.pointerEvents='auto'}
    window.vxmClaimSpin=function(){
      if(reduce)return;
      var c=document.querySelector('.vxc.big');if(!c)return;
      if(window.vxmImgMode)return window.vxmImgClaim(c);
      var k=c.querySelector('video.vc');if(!k)return;
      try{k.currentTime=0}catch(e){}
      c.classList.add('vxm-claiming');play(k);
    };
  }catch(e){}
})();
