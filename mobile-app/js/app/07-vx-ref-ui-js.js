(function(){
  var home=document.getElementById('dashTabHome'); if(!home) return;
  var loanCard=home.querySelector('.sacco-loan-card'), feed=home.querySelector('.sacco-tx-feed');
  if(!loanCard||!feed) return;
  function el(html){var d=document.createElement('div');d.innerHTML=html.trim();return d.firstChild;}
  var fmt=function(n){return Number(n).toLocaleString('en-US')};

  /* ---------- Quick Send ---------- */
  var quick=el('<div class="vx-card" id="vxQuick"><div class="vx-head"><span class="vx-title">Transfer</span><button type="button" class="vx-link" onclick="vxLater(\'Sending money to another member\')">See all</button></div><div class="vx-people">'+
    '<button type="button" class="vx-person" onclick="vxLater(\'Sending money to another member\')"><span class="vx-av new"><svg class="vi" width="20" height="20" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-plus"/></svg></span><span class="vx-name">New</span></button></div></div>');
  loanCard.parentNode.insertBefore(quick,loanCard);

  /* ---------- Report: hatched bars ---------- */
  var MONTHS=[],DATA={dep:[0,0,0,0,0,0],wd:[0,0,0,0,0,0]},mode='dep',active=5;
  var short=function(n){return n>=1e6?+(n/1e6).toFixed(1)+'M':n>=1000?+(n/1000).toFixed(1)+'K':String(+n.toFixed(1))};
  /* a round top value, so that the four lines of the scale are easy to read */
  var top=function(a){var m=Math.max.apply(0,a)/4,p=Math.pow(10,Math.floor(Math.log10(m||100)));return 4*p*[1,2,2.5,5,10].find(function(k){return k*p>=m})};
  var report=el('<div id="vxReport" class="vx-card"><div class="vx-head"><span class="vx-title">Report</span><button type="button" class="vx-link" onclick="openPassbookModal()">Passbook</button></div>'+
    '<div class="vx-seg"><button type="button" data-m="dep" class="on">Deposits</button><button type="button" data-m="wd">Withdrawals</button></div>'+
    '<div class="vx-green"><div class="vx-g-top"><div><div class="vx-g-lbl" id="vxRepLbl">Total Deposits</div><div class="vx-g-val" id="vxRepVal"></div></div><span class="vx-chip" id="vxRepChip"></span></div><svg id="vxBars" viewBox="0 0 340 206" xmlns="http://www.w3.org/2000/svg" font-family="Poppins,sans-serif"></svg></div></div>');
  function drawBars(){
    var d=DATA[mode],max=top(d),base=170,H=132,x0=44,step=49,w=34,out='';
    out+='<defs><linearGradient id="vxActive" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#6BFF8F"/><stop offset="1" stop-color="#51A05E"/></linearGradient><pattern id="vxHatch" width="5" height="5" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="5" height="5" fill="rgba(83,254,122,.10)"/><line x1="0" y1="0" x2="0" y2="5" stroke="rgba(83,254,122,.42)" stroke-width="1.6"/></pattern></defs>';
    for(var t=1;t<=4;t++){var y=base-(t/4)*H;out+='<text x="6" y="'+(y+4)+'" font-size="10" fill="rgba(255,255,255,.5)" font-weight="500">'+short(max/4*t)+'</text>';}
    d.forEach(function(v,i){
      var h=Math.max(v?18:6,v/max*H),x=x0+i*step,y=base-h,on=i===active;
      out+='<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx="'+Math.min(17,h/2)+'" fill="'+(on?'url(#vxActive)':'url(#vxHatch)')+'" />';
      out+='<text x="'+(x+w/2)+'" y="196" text-anchor="middle" font-size="10.5" fill="rgba(255,255,255,.7)" font-weight="500">'+MONTHS[i]+'</text>';
      out+='<rect class="vx-hit" data-i="'+i+'" x="'+(x-6)+'" y="10" width="'+(w+12)+'" height="'+(base-10+30)+'" fill="transparent"/>';
      if(on){var cx=x+w/2,ty=y-36;
        out+='<rect x="'+(cx-36)+'" y="'+ty+'" width="72" height="26" rx="13" fill="#53FE7A"/><path d="M'+(cx-6)+' '+(ty+26)+' L'+cx+' '+(ty+33)+' L'+(cx+6)+' '+(ty+26)+'Z" fill="#53FE7A"/>'+
        '<text x="'+cx+'" y="'+(ty+17)+'" text-anchor="middle" font-size="11" font-weight="700" fill="#112213">ETB '+(v>=1e6?short(v):fmt(v))+'</text>';}
    });
    document.getElementById('vxBars').innerHTML=out;
    var sum=d.reduce(function(a,b){return a+b},0);
    document.getElementById('vxRepVal').textContent='ETB '+sum.toLocaleString('en-US',{minimumFractionDigits:2});
    document.getElementById('vxRepLbl').textContent=mode==='dep'?'Total Deposits':'Total Withdrawals';
    document.getElementById('vxRepChip').innerHTML=VXI.icon(mode==='dep'?'arrow-ne':'arrow-se',12)+' 6 months';
  }
  /* ---------- Trend: smooth lines ---------- */
  var SAV=[0,0,0,0,0,0,0,0,0,0,0,0],SHR=SAV.slice();
  var W=340,Hh=170,pl=10,pr=10,pt=36,pb=22,TM=4000,idx=11;
  function X(i){return pl+i*((W-pl-pr)/(SAV.length-1))}
  function Y(v){return Hh-pb-(v/TM)*(Hh-pb-pt)}
  function smooth(a){var p=a.map(function(v,i){return [X(i),Y(v)]}),d='M'+p[0][0]+' '+p[0][1];
    for(var i=0;i<p.length-1;i++){var p0=p[i-1]||p[i],p1=p[i],p2=p[i+1],p3=p[i+2]||p2;
      d+=' C'+(p1[0]+(p2[0]-p0[0])/6)+' '+(p1[1]+(p2[1]-p0[1])/6)+' '+(p2[0]-(p3[0]-p1[0])/6)+' '+(p2[1]-(p3[1]-p1[1])/6)+' '+p2[0]+' '+p2[1];}
    return d;}
  var trend=el('<div id="vxTrend" class="vx-card vx-trend"><div class="vx-head"><span class="vx-title">Portfolio Growth</span><button type="button" class="vx-link" onclick="switchDashTab(\'accounts\')">Details</button></div>'+
    '<div class="vx-t-val" id="vxTVal"></div><div class="vx-t-sub">Savings + Share Capital · 12 months</div>'+
    '<svg id="vxLine" viewBox="0 0 340 170" xmlns="http://www.w3.org/2000/svg" font-family="Poppins,sans-serif"></svg>'+
    '<div class="vx-legend"><span><i style="background:#53FE7A"></i>Savings</span><span><i style="background:#51A05E"></i>Shares</span></div></div>');
  var TM_LABELS=[];
  function drawLine(){
    var o='<defs><linearGradient id="vxArea" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#53FE7A" stop-opacity=".38"/><stop offset="1" stop-color="#53FE7A" stop-opacity="0"/></linearGradient></defs>';
    for(var g=0;g<4;g++){var gy=pt+g*((Hh-pb-pt)/3);o+='<line x1="0" x2="340" y1="'+gy+'" y2="'+gy+'" stroke="rgba(255,255,255,.06)"/>';}
    o+='<path d="'+smooth(SAV)+' L'+X(SAV.length-1)+' '+(Hh-pb)+' L'+X(0)+' '+(Hh-pb)+'Z" fill="url(#vxArea)"/>';
    o+='<path d="'+smooth(SHR)+'" fill="none" stroke="#51A05E" stroke-width="1.4" stroke-linecap="round"/>';
    o+='<path d="'+smooth(SAV)+'" fill="none" stroke="#53FE7A" stroke-width="1.8" stroke-linecap="round"/>';
    var cx=X(idx),cy=Y(SAV[idx]);
    o+='<line x1="0" x2="340" y1="'+cy+'" y2="'+cy+'" stroke="#53FE7A" stroke-opacity=".55" stroke-dasharray="4 4"/>';
    o+='<line x1="'+cx+'" x2="'+cx+'" y1="'+(cy+8)+'" y2="'+(Hh-pb)+'" stroke="rgba(255,255,255,.35)" stroke-dasharray="3 3"/>';
    o+='<circle cx="'+cx+'" cy="'+cy+'" r="9" fill="rgba(83,254,122,.28)"/><circle cx="'+cx+'" cy="'+cy+'" r="5.5" fill="#fff" stroke="#53FE7A" stroke-width="2.5"/>';
    var tx=Math.min(Math.max(cx,38),W-38);
    o+='<rect x="'+(tx-38)+'" y="'+(cy-34)+'" width="76" height="24" rx="12" fill="#53FE7A"/><text x="'+tx+'" y="'+(cy-18)+'" text-anchor="middle" font-size="11" font-weight="700" fill="#0A140B">ETB '+(SAV[idx]>=1e6?short(SAV[idx]):fmt(SAV[idx]))+'</text>';
    TM_LABELS.forEach(function(m,k){o+='<text x="'+X(k*2)+'" y="'+(Hh-5)+'" text-anchor="'+(k?'middle':'start')+'" font-size="10" fill="#ACB6AD">'+m+'</text>';});
    document.getElementById('vxLine').innerHTML=o;
    document.getElementById('vxTVal').textContent='ETB '+(SAV[idx]+SHR[idx]).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
  }
  /* ---------- Referral pill ---------- */
  var promo=el('<button type="button" class="vx-promo" onclick="openWinAndEarnModal()"><span class="vx-promo-ic"><svg class="vi" width="20" height="20" style="color:#0A140B" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-gift"/></svg></span><span class="vx-promo-tx"><b>Invite a friend</b><span>Share the link to this app</span></span><span class="vx-promo-go"><svg class="vi" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-arrow-r"/></svg></span></button>');
  var accPane=document.getElementById('dashTabAccounts'); if(accPane){accPane.appendChild(report);}else{feed.parentNode.insertBefore(report,feed);} feed.parentNode.insertBefore(trend,feed); feed.parentNode.insertBefore(promo,feed);
  drawBars(); drawLine();
  /* rows of my_history(): the last 12 months of this member */
  window.vxSetHistory=function(rows){
    var name=function(r){return new Date(r.month+'-15').toLocaleDateString('en-US',{month:'short'})},col=function(a,k){return a.map(function(r){return Number(r[k])||0})},half=rows.slice(-6);
    MONTHS=half.map(name);DATA={dep:col(half,'in'),wd:col(half,'out')};SAV=col(rows,'savings');SHR=col(rows,'shares');
    TM=top(SAV.concat(SHR));TM_LABELS=rows.filter(function(r,i){return i%2===0}).map(name);idx=rows.length-1;active=5;drawBars();drawLine();
  };

  report.querySelector('.vx-seg').addEventListener('click',function(e){var b=e.target.closest('button[data-m]');if(!b)return;mode=b.dataset.m;
    report.querySelectorAll('.vx-seg button').forEach(function(x){x.classList.toggle('on',x===b)});drawBars();});
  report.querySelector('#vxBars').addEventListener('click',function(e){var h=e.target.closest('.vx-hit');if(h){active=+h.dataset.i;drawBars();}});
  var svg=trend.querySelector('#vxLine'),drag=false;
  function mv(e){var r=svg.getBoundingClientRect(),x=(e.clientX-r.left)/r.width*W;
    var i=Math.round((x-pl)/((W-pl-pr)/(SAV.length-1)));i=Math.max(0,Math.min(SAV.length-1,i));if(i!==idx){idx=i;drawLine();}}
  svg.addEventListener('pointerdown',function(e){drag=true;mv(e)});
  svg.addEventListener('pointermove',function(e){if(drag||e.pointerType==='mouse')mv(e)});
  window.addEventListener('pointerup',function(){drag=false});

  /* ---------- Activity rows: add a right-hand tag ---------- */
  var TAG={deposit:'Deposit',shares:'Share Capital',fee:'Fee',loan:'Loan'};
  function tagRows(){document.querySelectorAll('#dashTxList .sacco-tx-row').forEach(function(r){
    if(r.querySelector('.vx-tx-tag'))return;var ic=r.querySelector('.sacco-tx-icon'),k='deposit';
    ['shares','fee','loan'].forEach(function(c){if(ic&&ic.classList.contains(c))k=c});
    var right=r.querySelector('.sacco-tx-right');if(right){var t=document.createElement('span');t.className='vx-tx-tag';t.textContent=TAG[k];right.appendChild(t);}});}
  if(typeof window.renderDashboardTransactions==='function'){
    var orig=window.renderDashboardTransactions;
    window.renderDashboardTransactions=function(){var r=orig.apply(this,arguments);tagRows();return r;};
  }
  tagRows();
})();
