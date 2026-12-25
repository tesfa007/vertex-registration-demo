(function(){
  var app=document.querySelector('.sacco-dashboard-app'),host=document.querySelector('#dashTabHome .sacco-tx-feed');
  if(!app||!host||document.getElementById('vxiTiles'))return;
  var $=function(id){return document.getElementById(id)};
  var fmt=function(n,d){return Number(n).toLocaleString('en-US',{minimumFractionDigits:d||0,maximumFractionDigits:d||0})};
  var ease=function(t){return 1-Math.pow(1-t,4)};
  function count(el,to,dec,pre,suf,ms,from){var s=performance.now(),f=from||0;ms=ms||1000;(function st(t){var p=Math.min(1,(t-s)/ms);el.textContent=(pre||'')+fmt(f+(to-f)*ease(p),dec)+(suf||'');if(p<1)requestAnimationFrame(st)})(s)}

  /* ================= REAL DATA from appState ================= */
  var N=56, CLAIM_KEY=function(){return 'vxiClaimed:'+(appState.member.memberNumber||'')}, rate=function(){return (appState.member.savingRate||0)/100};
  function D(){try{return appState.dashboard}catch(e){return {savingsBalance:0,sharesCount:0,sharePrice:1000,transactions:[]}}}
  function monthly(){return Number(appState.member.monthlySavings)||0}
  var HZ={'1M':{days:30,lab:'1 month'},'3M':{days:91,lab:'3 months'},'6M':{days:182,lab:'6 months'},'1Y':{days:365,lab:'1 year'}};
  /* projected savings: current balance + 8.5% p.a. + monthly auto-deposit */
  function series(k){
    var B=D().savingsBalance||0,m=monthly(),days=HZ[k].days,a=[];
    for(var i=0;i<N;i++){var d=days*i/(N-1);a.push(B+B*rate()*d/365+m*d/30)}
    return a;
  }
  function labelAt(k,i){
    var d=new Date(Date.now()+HZ[k].days*i/(N-1)*864e5);
    return d.toLocaleDateString('en-US',{month:'short',day:'numeric'});
  }
  function xLabels(k){var n=k==='1M'?4:5,o=[];for(var i=0;i<n;i++)o.push(labelAt(k,Math.round(i/(n-1)*(N-1))));return o}
  /* breakdown from real transactions */
  var CAT={savings:'Savings',shares:'Shares',fee:'Fees',loans:'Loans',loan:'Loans'};
  function breakdown(){
    var m={};(D().transactions||[]).filter(function(t){return t.status==='Completed'}).forEach(function(t){var c=CAT[t.category]||'Other';m[c]=(m[c]||0)+Math.abs(+t.amount||0)});
    return Object.keys(m).map(function(k){return[k,m[k]]}).sort(function(a,b){return b[1]-a[1]});
  }
  /* points and levels of the credit score, from my_credit() */
  function CR(){return D().credit||{points:0,parts:{},full:{}}}
  var TIERS=[['Bronze',0],['Silver',400],['Gold',700]];
  var OFFERS=[{id:'dep',part:'start',pts:100,t:'First deposit',s:'Savings account funded',ok:function(){return CR().parts.start>0}},
              {id:'shr',part:'shares',pts:150,t:'Shareholder',s:'Share capital paid',ok:function(){return CR().parts.shares>0&&CR().parts.shares>=CR().full.shares}}];
  function claimed(){try{return JSON.parse(localStorage.getItem(CLAIM_KEY())||'[]')}catch(e){return[]}}
  function saveClaim(a){try{localStorage.setItem(CLAIM_KEY(),JSON.stringify(a))}catch(e){}}
  function points(){
    var c=CR();TIERS[1][1]=c.silver_from||400;TIERS[2][1]=c.gold_from||700;
    OFFERS.forEach(function(o){if(c.full[o.part]!=null)o.pts=c.full[o.part]});
    return c.points||0;
  }
  function tier(p){var i=0;TIERS.forEach(function(t,k){if(p>=t[1])i=k});return i}

  /* ================= HOME ROWS ================= */
  var tiles=document.createElement('section');tiles.id='vxiTiles';tiles.className='vxi-tiles';
  var arrow='<svg class="vi" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-chev-r"/></svg>';
  tiles.innerHTML=
   '<button type="button" class="vxi-tile" data-open="stats"><div class="vxi-vis"><svg class="vxi-spark" id="vxiSpark" viewBox="0 0 76 44"></svg></div>'+
    '<div class="vxi-tx"><div class="vxi-k">Savings outlook</div><div class="vxi-v" id="vxiOut"></div><div class="vxi-s" id="vxiOutS"></div></div><span class="vxi-go">'+arrow+'</span></button>'+
   '<button type="button" class="vxi-tile" data-open="rewards"><div class="vxi-vis"><svg class="vxi-ring" viewBox="0 0 44 44" width="44" height="44"><circle class="t" cx="22" cy="22" r="18"/><circle class="f" id="vxiRingF" cx="22" cy="22" r="18"/><use href="#vi-sparkle" x="14.5" y="14.5" width="15" height="15" fill="#53FE7A" class="vi-ring-ic"/></svg></div>'+
    '<div class="vxi-tx"><div class="vxi-k">Member level</div><div class="vxi-v" id="vxiLv"></div><div class="vxi-s" id="vxiLvS"></div></div><span class="vxi-go">'+arrow+'</span></button>';
  var rk=document.querySelector('.prestige-level-card');if(rk&&rk.parentNode){rk.parentNode.insertBefore(tiles,rk)}else{host.parentNode.insertBefore(tiles,host)}

  function spark(){
    var a=series('6M'),mn=a[0],mx=a[N-1],r=(mx-mn)||1;
    var l='M'+a.map(function(v,i){return(i/(N-1)*74+1).toFixed(1)+' '+(40-(v-mn)/r*34).toFixed(1)}).join(' L');
    $('vxiSpark').innerHTML='<defs><linearGradient id="vxiSg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#53FE7A" stop-opacity=".3"/><stop offset="1" stop-color="#53FE7A" stop-opacity="0"/></linearGradient></defs><path class="a" d="'+l+' L75 44 L1 44Z"/><path class="l" pathLength="1" d="'+l+'"/><circle cx="75" cy="6" r="3"/>';
  }
  var lastSig='';
  function syncHome(){
    var d=D(),sig=[d.savingsBalance,d.sharesCount,monthly(),claimed().join(),rate(),points(),TIERS.join()].join('|');
    if(sig===lastSig)return;lastSig=sig;
    var s6=series('6M'),end=s6[N-1];
    $('vxiOut').innerHTML='ETB '+fmt(end)+' <em>in 6 mo</em>';
    $('vxiOut').lastChild.style.fontSize='12px';
    $('vxiOutS').textContent='Now ETB '+fmt(d.savingsBalance||0)+' · +ETB '+fmt(monthly())+'/mo';
    spark();
    var p=points(),ti=tier(p),nx=TIERS[ti+1];
    $('vxiLv').textContent=TIERS[ti][0];
    $('vxiLvS').textContent=fmt(p)+' pts'+(nx?' · '+fmt(nx[1]-p)+' to '+nx[0]:' · top level');
    var frac=nx?(p-TIERS[ti][1])/(nx[1]-TIERS[ti][1]):1;
    $('vxiRingF').style.strokeDashoffset=(113*(1-Math.max(.04,Math.min(1,frac)))).toFixed(1);
  }
  syncHome();window.vxSyncOutlook=syncHome;

  /* ================= SHEETS ================= */
  function sheet(id,title,inner){
    var s=document.createElement('div');s.className='vxi-sheet';s.id=id;
    s.innerHTML='<div class="vxi-top"><button class="vxi-circ" data-close aria-label="Back"><svg class="vi" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-chev-l"/></svg></button><h2>'+title+'</h2><span style="width:38px"></span></div>'+inner;
    app.appendChild(s);return s;
  }
  var stats=sheet('vxiStats','Savings outlook',
   '<div class="vxi-rise"><div class="vxi-seg" id="vxiSeg"><i></i><button data-p="1M">1M</button><button data-p="3M">3M</button><button data-p="6M" class="on">6M</button><button data-p="1Y">1Y</button></div>'+
   '<div><div class="vxi-amt"><span id="vxiAmt">0</span><span class="vxi-chip" id="vxiChip"></span></div><div class="vxi-sub" id="vxiSub"></div></div>'+
   '<div><div class="vxi-chart" id="vxiChart"><div class="vxi-tip" id="vxiTip"></div></div><div class="vxi-xl" id="vxiXl"></div><div class="vxw-split" id="vxiSplit"></div><div class="vxw-key"><span><i></i>Keep saving</span><span><i></i>No new deposits</span></div></div>'+
   '<div class="vxi-card"><div class="vxi-h">Where it went<span id="vxiRange"></span></div><div class="vxi-bars" id="vxiBars"></div><div id="vxiList"></div></div></div>');
  var rews=sheet('vxiRewards','Rewards',
   '<div class="vxi-rise"><div class="vxi-coins" id="vxiCoins"><div class="vxc b"><div class="vxc-sh"></div><div class="vxc-cn"><video class="vw" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vg" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vc" muted playsinline preload="auto" disablepictureinpicture></video></div></div><div class="vxc s"><div class="vxc-sh"></div><div class="vxc-cn"><video class="vw" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vg" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vc" muted playsinline preload="auto" disablepictureinpicture></video></div></div><div class="vxc g"><div class="vxc-sh"></div><div class="vxc-cn"><video class="vw" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vg" muted loop playsinline preload="auto" disablepictureinpicture></video><video class="vc" muted playsinline preload="auto" disablepictureinpicture></video></div></div></div>'+
   '<div class="vxi-card" style="margin-top:0"><div class="vxi-lvl"><b id="vxiTier">Silver</b><b id="vxiPts">0</b></div><div class="vxi-sub" id="vxiToNext"></div>'+
   '<div class="vxi-steps" id="vxiSteps"><i></i><i></i><i></i></div><div class="vxi-lbls"><span>Bronze</span><span>Silver</span><span>Gold</span></div></div>'+
   '<div class="vxi-card"><div class="vxi-h">Claim your rewards</div><div id="vxiRw"></div></div></div>');

  /* ----- chart ----- */
  var cur='6M',shown=series('6M'),cache=shown.slice(),W=320,H=150,raf=0,ch=$('vxiChart'),pts2=[];
  ch.insertAdjacentHTML('afterbegin','<svg viewBox="0 0 '+W+' '+H+'"><defs><linearGradient id="vxiLg" x1="0" x2="1"><stop offset="0" stop-color="#33C759"/><stop offset="1" stop-color="#53FE7A"/></linearGradient><linearGradient id="vxiAg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#53FE7A" stop-opacity=".3"/><stop offset="1" stop-color="#53FE7A" stop-opacity="0"/></linearGradient></defs>'+
   '<path id="vxiA" fill="url(#vxiAg)"/><path id="vxiSel" fill="#53FE7A" opacity="0"/><path class="ln" id="vxiL" pathLength="1"/><line id="vxiV" y1="0" y2="'+H+'" stroke="#53FE7A" stroke-dasharray="3 4" opacity="0"/><circle id="vxiHalo" r="9" fill="#53FE7A" opacity="0"/><circle id="vxiDot" r="4.5" fill="#53FE7A" stroke="#070F08" stroke-width="2" opacity="0"/></svg>');
  var CN=7,sel6=CN-1,GW=360,GH=200,box=document.createElement('div');box.className='vxw';ch.appendChild(box);
  function bi(k){return Math.round(k/(CN-1)*(N-1))}
  function curve(p){var d='M'+p[0][0]+' '+p[0][1];for(var i=0;i<p.length-1;i++){var a=p[i-1]||p[i],b=p[i],c=p[i+1],e=p[i+2]||c;
    d+=' C'+(b[0]+(c[0]-a[0])/6)+' '+(b[1]+(c[1]-a[1])/6)+' '+(c[0]-(e[0]-b[0])/6)+' '+(c[1]-(e[1]-b[1])/6)+' '+c[0]+' '+c[1]}return d}
  function paint(d){
    var H2=220,L=18,R=18,T=24,k,A=[],mx=Math.max.apply(0,d)||1,mn=Math.min.apply(0,d),rg=(mx-mn)||1;
    for(k=0;k<CN;k++)A.push([L+k*(GW-L-R)/(CN-1),H2-44-(d[bi(k)]-mn)/rg*(H2-44-T)]);
    var la='M'+A[0][0]+' '+A[0][1];for(k=1;k<CN;k++){var p=A[k-1],q=A[k],h=(q[0]-p[0])*.55;la+=' C'+(p[0]+h)+' '+p[1]+' '+(q[0]-h)+' '+q[1]+' '+q[0]+' '+q[1]}
    var P=A[sel6],gn=d[bi(sel6)]-d[0],mm={'1M':1,'3M':3,'6M':6,'1Y':12}[cur],put=monthly()*mm*sel6/(CN-1),it=Math.max(0,gn-put);
    var sp=$('vxiSplit');if(sp)sp.innerHTML='<div><small>You add</small><b>ETB '+fmt(put)+'</b></div><div><small>Interest earned</small><b>+ETB '+fmt(it)+'</b></div>';
    box.innerHTML='<div class="vxw-d">\u2191 ETB '+fmt(gn)+' <span>from today</span></div><svg viewBox="0 0 '+GW+' '+H2+'"><defs><linearGradient id="vxwA" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#53FE7A" stop-opacity=".38"/><stop offset="1" stop-color="#53FE7A" stop-opacity="0"/></linearGradient></defs>'+
      '<path d="'+la+' L'+A[CN-1][0]+' '+H2+' L'+A[0][0]+' '+H2+'Z" fill="url(#vxwA)"/>'+
      '<path d="M'+P[0]+' '+P[1]+'V'+H2+'" stroke="rgba(255,255,255,.22)"/>'+
      '<path d="'+la+'" fill="none" stroke="#53FE7A" stroke-width="3.5" stroke-linecap="round" style="filter:drop-shadow(0 0 7px rgba(83,254,122,.85))"/>'+
      '<circle cx="'+P[0]+'" cy="'+P[1]+'" r="13" fill="#53FE7A" opacity=".22"/><circle cx="'+P[0]+'" cy="'+P[1]+'" r="7" fill="#050808" stroke="#7CFF9C" stroke-width="3.5"/></svg>';
    [].forEach.call($('vxiXl').children,function(el,j){el.classList.toggle('on',j===sel6)});
  }
  function meta(){
    var d=cache,B=d[0],pct=B?(d[N-1]-B)/B*100:0;
    $('vxiChip').innerHTML=VXI.icon('arrow-up',12)+' '+pct.toFixed(1)+'%';
    $('vxiSub').textContent='Estimate · +ETB '+fmt(monthly())+'/mo · '+(+(rate()*100).toFixed(2))+'% a year';
    var h='';for(var k=0;k<CN;k++)h+='<span>'+(k?labelAt(cur,bi(k)):'Today')+'</span>';$('vxiXl').innerHTML=h;paint(shown);
  }
  function morph(to,ms){cancelAnimationFrame(raf);var from=shown.slice(),s=performance.now();(function f(t){var p=Math.min(1,(t-s)/ms),e=ease(p);shown=from.map(function(v,i){return v+(to[i]-v)*e});paint(shown);if(p<1)raf=requestAnimationFrame(f)})(s)}
  function intro(){var L=$('vxiL'),A=$('vxiA');L.style.transition='none';L.style.strokeDasharray=1;L.style.strokeDashoffset=1;A.style.transition='none';A.style.opacity=0;
    requestAnimationFrame(function(){requestAnimationFrame(function(){L.style.transition='stroke-dashoffset 1.6s cubic-bezier(.3,.6,.2,1)';L.style.strokeDashoffset=0;A.style.transition='opacity 1.2s .8s';A.style.opacity=1})})}
  function scrub(e){
    var b=ch.getBoundingClientRect(),x=Math.max(0,Math.min(1,(e.clientX-b.left)/b.width));sel6=Math.round(x*(CN-1));paint(shown);
    $('vxiAmt').textContent='ETB '+fmt(cache[bi(sel6)],2);
  }
  function endScrub(){}
  ch.addEventListener('pointerdown',function(e){try{ch.setPointerCapture(e.pointerId)}catch(_){};scrub(e)});
  ch.addEventListener('pointermove',function(e){if(e.pointerType==='mouse'||e.buttons)scrub(e)});
  ['pointerup','pointerleave','pointercancel'].forEach(function(n){ch.addEventListener(n,endScrub)});
  function setSeg(i){$('vxiSeg').querySelector('i').style.transform='translateX('+(i*100)+'%)'}
  $('vxiSeg').addEventListener('click',function(e){
    var b=e.target.closest('button');if(!b)return;
    var bs=[].slice.call(this.querySelectorAll('button'));bs.forEach(function(x){x.classList.toggle('on',x===b)});setSeg(bs.indexOf(b));
    var prev=cache[bi(sel6)];sel6=CN-1;cur=b.dataset.p;cache=series(cur);meta();morph(cache,700);count($('vxiAmt'),cache[N-1],2,'ETB ','',800,prev);
    try{navigator.vibrate&&navigator.vibrate(8)}catch(_){}
  });

  /* ----- breakdown ----- */
  var op=[1,.7,.45,.25,.2],sel=-1;
  function cats_(){
    var c=breakdown(),tot=c.reduce(function(s,x){return s+x[1]},0)||1;
    $('vxiRange').textContent='ETB '+fmt(tot);
    if(!c.length){$('vxiBars').innerHTML='';$('vxiList').innerHTML='<div class="vxi-empty">No activity yet</div>';return}
    $('vxiBars').innerHTML=c.map(function(x,i){return'<i style="--i:'+i+';flex:'+x[1]+';opacity:'+op[i%5]+'"></i>'}).join('');
    $('vxiList').innerHTML=c.map(function(x,i){return'<div class="vxi-li" data-i="'+i+'" style="--i:'+i+'"><span class="d" style="opacity:'+op[i%5]+'"></span><div>'+x[0]+'<small>'+Math.round(x[1]/tot*100)+'%</small></div><b>ETB '+fmt(x[1])+'</b></div>'}).join('');
    sel=-1;
  }
  stats.addEventListener('click',function(e){
    var t=e.target.closest('.vxi-li,.vxi-bars i');if(!t)return;
    var i=t.dataset.i!=null?+t.dataset.i:[].indexOf.call(t.parentNode.children,t);sel=sel===i?-1:i;
    [].forEach.call($('vxiBars').children,function(b,k){b.style.opacity=sel<0||sel===k?op[k%5]:.15});
    [].forEach.call($('vxiList').children,function(r,k){r.style.opacity=sel<0||sel===k?1:.35});
  });

  /* ----- rewards ----- */
  var shownPts=0;
  function fills(){
    var p=points(),ti=tier(p),f=TIERS.map(function(t,i){var lo=t[1],hi=TIERS[i+1]?TIERS[i+1][1]:lo+1;return i<ti?1:i===ti?(i===2?1:(p-lo)/(hi-lo)):0});
    [].forEach.call($('vxiSteps').children,function(x,i){x.style.setProperty('--f',Math.max(0,Math.min(1,f[i])))});
    var nx=TIERS[ti+1];$('vxiTier').textContent=TIERS[ti][0];
    $('vxiToNext').textContent=nx?fmt(nx[1]-p)+' points to '+nx[0]:'Top level reached';
    [].forEach.call($('vxiCoins').children,function(c,i){c.classList.toggle('big',i===ti)});
  }
  function rwList(){
    var c=claimed();
    $('vxiRw').innerHTML=OFFERS.map(function(o,i){var done=c.indexOf(o.id)>-1,ok=o.ok();
      return'<div class="vxi-rw"><div class="ic"><svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-sparkle"/></svg></div><div class="tx"><b>+'+o.pts+'</b><em>Points</em><small>'+o.t+' · '+(ok?o.s:'Not yet unlocked')+'</small></div><button class="vxi-claim'+(done?' done':'')+'" data-r="'+i+'"'+(ok||done?'':' disabled style="opacity:.35;pointer-events:none"')+'>'+(done?'Claimed ' + VXI.icon('check',12):'Claim')+'</button></div>'}).join('');
  }
  function burst(btn){for(var i=0;i<14;i++){var s=document.createElement('span');s.className='vxi-sp';btn.appendChild(s);var a=i/14*Math.PI*2,r=34+Math.random()*28;
    var an=s.animate([{transform:'translate(-50%,-50%) scale(1)',opacity:1},{transform:'translate(calc(-50% + '+Math.cos(a)*r+'px),calc(-50% + '+Math.sin(a)*r+'px)) scale(0)',opacity:0}],{duration:700+Math.random()*300,easing:'cubic-bezier(.2,.8,.2,1)'});an.onfinish=function(){s.remove()}}}
  rews.addEventListener('click',function(e){
    var b=e.target.closest('.vxi-claim');if(!b||b.classList.contains('done'))return;
    var o=OFFERS[+b.dataset.r],c=claimed();if(c.indexOf(o.id)>-1||!o.ok())return;
    var from=Math.max(0,points()-o.pts);c.push(o.id);saveClaim(c);b.classList.add('done');b.innerHTML='Claimed '+VXI.icon('check',12);burst(b);
    var p=points();count($('vxiPts'),p,0,'',' points',900,from);fills();syncHome();
    try{navigator.vibrate&&navigator.vibrate([10,30,10])}catch(_){}
  });

  /* ================= open / close ================= */
  function open(which){
    app.scrollTop=0;
    if(which==='stats'){
      cur='6M';sel6=CN-1;cache=series(cur);shown=cache.slice();
      [].forEach.call($('vxiSeg').querySelectorAll('button'),function(x){x.classList.toggle('on',x.dataset.p==='6M')});setSeg(2);
      stats.classList.add('open');paint(shown);meta();intro();cats_();
      setTimeout(function(){count($('vxiAmt'),cache[N-1],2,'ETB ','',1200,D().savingsBalance||0)},250);
    }else{
      rews.classList.add('open');rwList();
      [].forEach.call($('vxiSteps').children,function(x){x.style.setProperty('--f',0)});
      var p=points();setTimeout(function(){fills();count($('vxiPts'),p,0,'',' points',1200)},350);
    }
  }
  setSeg(2);
  /* existing Portfolio Growth card: its Details link now opens the real-data sheet */
  var det=document.querySelector('#vxTrend .vx-link');
  if(det){det.removeAttribute('onclick');det.addEventListener('click',function(){open('stats')})}
  tiles.addEventListener('click',function(e){var t=e.target.closest('[data-open]');if(t)open(t.dataset.open)});
  app.addEventListener('click',function(e){var c=e.target.closest('[data-close]');if(c)c.closest('.vxi-sheet').classList.remove('open')});
})();
