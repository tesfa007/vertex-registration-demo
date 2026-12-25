(function(){
  var reduce=window.matchMedia&&matchMedia('(prefers-reduced-motion:reduce)').matches;
  function $(s,r){return (r||document).querySelector(s)}
  /* sheen layer on hero card */
  function sheen(){var h=$('.sacco-hero-card');if(h&&!$('.vxm-sheen',h)){var i=document.createElement('i');i.className='vxm-sheen';h.insertBefore(i,h.firstChild)}}
  /* count-up for balances */
  function countUp(el){
    if(!el||reduce)return;var t=el.textContent,m=t.match(/[\d][\d,]*(\.\d+)?/);if(!m)return;
    var num=parseFloat(m[0].replace(/,/g,'')),dec=(m[1]||'').length-(m[1]?1:0);if(!isFinite(num)||num<=0)return;
    var pre=t.slice(0,m.index),post=t.slice(m.index+m[0].length),t0=performance.now(),D=1100;
    (function f(n){var k=Math.min(1,(n-t0)/D),e=k===1?1:1-Math.pow(2,-10*k),v=num*e;
      el.textContent=pre+v.toLocaleString('en-US',{minimumFractionDigits:dec,maximumFractionDigits:dec})+post;
      if(k<1)requestAnimationFrame(f);else{el.textContent=t;el.classList.remove('vxm-tick');void el.offsetWidth;el.classList.add('vxm-tick')}})(t0);
  }
  function replay(){var a=$('.sacco-dashboard-app');if(!a)return;a.classList.add('vxm-replay');void a.offsetWidth;requestAnimationFrame(function(){requestAnimationFrame(function(){a.classList.remove('vxm-replay')})})}
  /* hook app functions without touching their code */
  function wrap(name,after){var fn=window[name];if(typeof fn!=='function')return;window[name]=function(){var r=fn.apply(this,arguments);try{after.apply(this,arguments)}catch(e){}return r}}
  wrap('openDashboardSheet',function(){sheen();replay();setTimeout(function(){countUp($('#dashHeroBalance'))},250)});
  wrap('switchHeroCard',function(){setTimeout(function(){countUp($('#dashHeroBalance'))},30)});
  wrap('switchDashTab',function(){sheen()});
  /* ripple */
  var SEL='.sacco-service-item,.vx-act-primary,.btn-sheet-submit,.sacco-tab-pill,.sacco-icon-btn,.vx-quick-item,.vxi-tile';
  document.addEventListener('pointerdown',function(e){
    if(reduce)return;var t=e.target.closest&&e.target.closest(SEL);if(!t)return;
    t.classList.add('vxm-host');var r=t.getBoundingClientRect(),d=document.createElement('span');d.className='vxm-rip';
    d.style.left=(e.clientX-r.left)+'px';d.style.top=(e.clientY-r.top)+'px';t.appendChild(d);setTimeout(function(){d.remove()},750)
  },{passive:true});
  /* glass service tiles: inline !important beats the app's heavy theme overrides */
  function glass(forceLight){
    var g=$('.sacco-services-grid');if(!g)return;
    var stg=document.getElementById('phoneStage');
    var isLight=(typeof forceLight==='boolean')?forceLight:(stg&&stg.classList.contains('vx-light'));
    g.style.setProperty('position','relative','important');g.style.setProperty('isolation','isolate','important');
    if(!$('.vxm-blobs',g)){var b=document.createElement('i');b.className='vxm-blobs';g.insertBefore(b,g.firstChild)}
    [].forEach.call(g.querySelectorAll('.sacco-service-item'),function(t){
      var st=t.style,P=function(k,v){st.setProperty(k,v,'important')};
      if(isLight){
        P('background','linear-gradient(150deg,#FFFFFF 0%,#F8F8F8 48%,#F1F1F1 100%)');
        P('-webkit-backdrop-filter','none');P('backdrop-filter','none');
        P('border','1px solid rgba(12,52,51,.10)');
        P('box-shadow','inset 0 1px 0 #FFFFFF,inset 0 -1px 0 rgba(12,52,51,.05),0 12px 24px -16px rgba(12,52,51,.38)');
      }else{
        P('background','linear-gradient(150deg,rgba(255,255,255,.07) 0%,rgba(255,255,255,0) 48%),rgba(14,17,16,.82)');
        P('-webkit-backdrop-filter','none');P('backdrop-filter','none');
        P('border','1px solid rgba(255,255,255,.08)');
        P('box-shadow','inset 0 1px 0 rgba(255,255,255,.14),inset 0 -1px 0 rgba(0,0,0,.3),0 12px 24px -16px rgba(0,0,0,.7)');
      }
      P('position','relative');
    });
  }
  window.vxApplyServiceTiles=glass;
  glass();wrap('openDashboardSheet',function(){glass()});
  /* hero card parallax tilt */
  (function(){if(reduce)return;var card=null;
    document.addEventListener('pointermove',function(e){var h=e.target.closest&&e.target.closest('.sacco-hero-card');
      if(!h){if(card){card.style.setProperty('--vxm-rx','0deg');card.style.setProperty('--vxm-ry','0deg');card.classList.remove('vxm-tilting');card=null}return}
      card=h;var r=h.getBoundingClientRect(),x=(e.clientX-r.left)/r.width-.5,y=(e.clientY-r.top)/r.height-.5;
      h.classList.add('vxm-tilting');h.style.setProperty('--vxm-ry',(x*7).toFixed(2)+'deg');h.style.setProperty('--vxm-rx',(-y*7).toFixed(2)+'deg')},{passive:true});
    document.addEventListener('pointerup',function(){if(card){card.style.setProperty('--vxm-rx','0deg');card.style.setProperty('--vxm-ry','0deg');card.classList.remove('vxm-tilting')}},{passive:true});
  })();
  sheen();
})();
