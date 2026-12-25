(function(){
  var root=document.getElementById('vxMap'),phone=document.getElementById('phoneStage');phone.appendChild(root);
  var stage=root.querySelector('.stage'),svg=root.querySelector('.geo'),pins=root.querySelector('.pins'),chips=root.querySelector('.chips'),input=root.querySelector('input');
  var B={bole:['Bole HQ','Bole Medhanialem Flagship','Edna Mall Plaza, 2nd floor'],kazanchis:['Kazanchis','Kazanchis Financial Hub','Intercontinental, Niger St'],piassa:['Piassa','Piassa Heritage Branch','Churchill Ave, Bank Row'],mexico:['Mexico','Mexico Square Hub','Genete Plaza, Lideta'],megenagna:['Megenagna','Megenagna Express','Marathon Complex, Yeka']};
  function xy(lat,lng){return [(lng-38.73)*11000,(9.055-lat)*11100]}
  var P={};for(var k in B){var c=VERTEX_BRANCH_COORDINATES[k];P[k]=xy(c.lat,c.lng)}
  var sel='bole',me=null,v={x:450,y:430,s:.5};
  function road(pts,w,col){return '<polyline points="'+pts+'" fill="none" stroke="var('+col+')" stroke-width="'+w+'" stroke-linecap="round" stroke-linejoin="round"/>'}
  var m=[360,500],seed=7,g='<g>',d='';
  function rnd(){seed=(seed*16807)%2147483647;return seed/2147483647}
  // side streets: a jittered mesh, so blocks look organic but stay the same each time
  var N=[],S=62;for(var iy=0;iy<44;iy++){N[iy]=[];for(var ix=0;ix<52;ix++)N[iy][ix]=[Math.round(-1200+ix*S+iy*9+rnd()*30),Math.round(-800+iy*S-ix*7+rnd()*30)]}
  N.forEach(function(row,y){row.forEach(function(p,x){[row[x+1],N[y+1]&&N[y+1][x]].forEach(function(q){if(q&&rnd()<.78)d+='M'+p+'L'+q})})});
  g+='<path d="'+d+'" fill="none" stroke="#1F2423" stroke-width="4" stroke-linecap="round"/>';
  g+='<path d="M180 30q130-90 330-60t240-30l20 110q-170 50-320 30T200 140zM400 540q60-40 120 0t-20 90q-80 20-100-90zM60 320q70-40 110 25t-60 75q-70-15-50-100zM820 620q90-50 150 20t-60 90q-100-10-90-110zM-250 620q80-30 100 50t-90 60q-60-30-10-110z" fill="#14201A"/>';
  g+='<path d="M640 760L1060 880" stroke="#2C3230" stroke-width="46" fill="none"/><path d="M655 764L1045 875" stroke="#59615E" stroke-width="3" stroke-dasharray="16 12" fill="none"/>';
  var main=[m+' 520,560 634,629 760,760 900,830 1300,990 1900,1200',m+' 300,360 245,228 230,60 180,-300 160,-900',m+' 390,440 412,416 440,250 470,80 520,-300 540,-900',m+' 500,455 660,400 796,365 1000,330 1350,240 1900,200',m+' 250,495 169,491 0,520 -300,600 -900,640',m+' 340,660 300,900 270,1200 200,1800'],
      ring='-900,420 -100,610 169,700 450,780 760,640 796,365 700,120 470,80 245,228 60,330 -100,610',
      minor=['245,228 60,120 -300,60 -900,0','470,80 800,-60 1200,-120 1900,-150','796,365 980,520 1300,620 1900,640','169,700 40,900 -100,1250','450,780 620,980 700,1400','169,491 120,300 -100,180 -500,200','760,640 1100,700 1500,900'];
  minor.forEach(function(p){g+=road(p,9,'--road')});
  [ring].concat(main).forEach(function(p,i){g+=road(p,i?20:15,'--case')});
  g+=road(ring,9,'--road');main.forEach(function(p){g+=road(p,13,'--major')});
  g+='<circle cx="360" cy="500" r="26" fill="#343A37" stroke="#0E1110" stroke-width="5"/><circle cx="360" cy="500" r="9" fill="#14201A"/>';
  function label(t,x,y,size,col,r){g+='<text x="'+x+'" y="'+y+'" transform="rotate('+(r||0)+' '+x+' '+y+')" font-size="'+size+'" font-weight="500" text-anchor="middle" fill="'+col+'" style="paint-order:stroke;stroke:#0E1110;stroke-width:5px;stroke-linejoin:round">'+t+'</text>'}
  [['Meskel Square',360,555],['Arat Kilo',520,215],['Lideta',170,575],['Bole',720,575],['Yeka',930,210],['Kirkos',450,700],['Arada',130,180],['Entoto',450,-10],['Gulele',20,40],['Shiro Meda',330,-150],['CMC',1180,160],['Ayat',1500,300],['Gerji',950,460],['Summit',1300,480],['Sarbet',150,850],['Kera',380,900],['Saris',600,1100],['Kality',420,1350],['Old Airport',-80,780],['Torhailoch',-240,520],['Kolfe',-330,230],['Bole Airport',850,890]].forEach(function(t){label(t[0],t[1],t[2],19,'#7F8884')});
  label('Bole Road',590,585,15,'#AEB6B2',29);label('Churchill Ave',290,338,15,'#AEB6B2',66);label('Haile G/Selassie St',590,412,15,'#AEB6B2',-18);label('Ring Road',300,748,15,'#7F8884',15);
  svg.innerHTML=g+'</g>';
  function draw(){
    var w=stage.clientWidth,h=stage.clientHeight;if(!w)return;
    svg.setAttribute('viewBox',(v.x-w/2/v.s)+' '+(v.y-h/2/v.s)+' '+w/v.s+' '+h/v.s);
    pins.querySelectorAll('[data-k],.me').forEach(function(e){var p=e.dataset.k?P[e.dataset.k]:me;e.style.left=(w/2+(p[0]-v.x)*v.s)+'px';e.style.top=(h/2+(p[1]-v.y)*v.s)+'px'});
  }
  function fit(){var a=Object.values(P).concat(me?[me]:[]),x=a.map(function(p){return p[0]}),y=a.map(function(p){return p[1]});
    var x0=Math.min.apply(0,x),x1=Math.max.apply(0,x),y0=Math.min.apply(0,y),y1=Math.max.apply(0,y),w=stage.clientWidth,h=stage.clientHeight;
    v.s=Math.max(.03,Math.min((w-170)/(x1-x0),Math.max(60,h-gap()-140)/(y1-y0),1.4));v.x=(x0+x1)/2+25/v.s;v.y=(y0+y1)/2+(gap()-90)/2/v.s;draw()}
  function gap(){return root.querySelector(".sheet").offsetHeight}
  var raf=0,calm=matchMedia('(prefers-reduced-motion: reduce)').matches;
  function fly(x,y,s,ms){cancelAnimationFrame(raf);if(calm){v.x=x;v.y=y;v.s=s;return draw()}
    var x0=v.x,y0=v.y,s0=v.s,t0=performance.now();ms=ms||650;
    raf=requestAnimationFrame(function step(now){var t=Math.min(1,Math.max(0,(now-t0)/ms)),e=1-Math.pow(1-t,4);v.x=x0+(x-x0)*e;v.y=y0+(y-y0)*e;v.s=s0*Math.pow(s/s0,e);draw();if(t<1)raf=requestAnimationFrame(step)})}
  function km(k){var c=VERTEX_BRANCH_COORDINATES[k],r=Math.PI/180,a=Math.pow(Math.sin((c.lat-me.lat)*r/2),2)+Math.cos(c.lat*r)*Math.cos(me.lat*r)*Math.pow(Math.sin((c.lng-me.lng)*r/2),2);return 12742*Math.asin(Math.sqrt(a))}
  function info(msg){root.querySelector('h3').textContent=B[sel][1];root.querySelector('p').textContent=msg||B[sel][2]+(me?' · '+km(sel).toFixed(1)+' km in a straight line':'')}
  function pick(k,move){sel=k;root.querySelectorAll('[data-k]').forEach(function(e){e.classList.toggle('on',e.dataset.k===k)});
    var c=chips.querySelector('[data-k="'+k+'"]');chips.scrollLeft=c.offsetLeft-chips.offsetLeft-60;
    if(move){var z=.65;fly(P[k][0],P[k][1]+(gap()-130)/2/z,z)}info();var c2=root.querySelector('.info');if(c2.animate&&!calm)c2.animate([{opacity:.3,transform:'translateY(8px)'},{opacity:1,transform:'none'}],{duration:300,easing:'ease-out'});root.querySelector('.tools').style.bottom=(gap()+24)+'px';draw()}
  for(var k in B){
    pins.insertAdjacentHTML('beforeend','<button class="pin" data-k="'+k+'" aria-label="'+B[k][1]+'"><b>'+B[k][0]+'</b><svg viewBox="0 0 24 29"><path d="M12 28S2 18 2 11a10 10 0 1 1 20 0c0 7-10 17-10 17z"/><circle cx="12" cy="11" r="3.5" style="fill:#fff;stroke:none"/></svg></button>');
    chips.insertAdjacentHTML('beforeend','<button data-k="'+k+'">'+B[k][0]+'</button>');
  }
  window.openBranchMap=function(k){root.classList.add('active');input.value='';fit();pick(B[k]?k:sel,!!B[k])};
  root.addEventListener('click',function(e){
    if(e.target===root)root.classList.remove('active');var t=e.target.closest('button');if(!t)return;e.stopPropagation();
    if(t.dataset.k)return pick(t.dataset.k,true);
    var a=t.dataset.a;
    if(a==='close')root.classList.remove('active');
    if(a==='in'||a==='out'){var z=Math.min(2.5,Math.max(.35,v.s*(a==='in'?1.5:.67)));fly(v.x,v.y,z,350)}
    if(a==='all'){var f=[v.x,v.y,v.s];fit();var t=[v.x,v.y,v.s];v.x=f[0];v.y=f[1];v.s=f[2];fly(t[0],t[1],t[2])}
    if(a==='go')openBranchGps(sel);
    if(a==='me'){var fail=function(){info('Location unavailable. Allow location access and try again.')};
      if(!navigator.geolocation)return fail();info('Finding your location…');
      navigator.geolocation.getCurrentPosition(function(pos){var c=pos.coords;me=xy(c.latitude,c.longitude);me.lat=c.latitude;me.lng=c.longitude;
        if(!pins.querySelector('.me'))pins.insertAdjacentHTML('beforeend','<i class="me"></i>');
        var near=Object.keys(B).sort(function(a,b){return km(a)-km(b)})[0];pick(near);fit()},fail,{timeout:8000})}
  });
  input.addEventListener('input',function(){var q=input.value.trim().toLowerCase();if(!q)return info();
    var hit=Object.keys(B).find(function(k){return B[k].join(' ').toLowerCase().indexOf(q)>-1});hit?pick(hit,true):info('No branch matches “'+input.value+'”. Try Bole or Piassa.')});
  var last=null;
  stage.addEventListener('pointerdown',function(e){if(e.target.closest('button,input'))return;cancelAnimationFrame(raf);last=[e.clientX,e.clientY];stage.setPointerCapture(e.pointerId)});
  stage.addEventListener('pointermove',function(e){if(!last)return;var z=stage.getBoundingClientRect().width/stage.clientWidth||1;v.x-=(e.clientX-last[0])/z/v.s;v.y-=(e.clientY-last[1])/z/v.s;last=[e.clientX,e.clientY];draw()});
  stage.addEventListener('pointerup',function(){last=null});stage.addEventListener('pointercancel',function(){last=null});
  stage.addEventListener('wheel',function(e){e.preventDefault();cancelAnimationFrame(raf);v.s=Math.min(2.5,Math.max(.35,v.s*(e.deltaY<0?1.12:.89)));draw()},{passive:false});
  window.addEventListener('resize',function(){if(root.classList.contains('active'))fit()});

  function fade(){var l=chips.scrollLeft>2,r=chips.scrollLeft<chips.scrollWidth-chips.clientWidth-2,g='linear-gradient(90deg,'+(l?'transparent,#000 28px':'#000,#000 28px')+',#000 calc(100% - 28px),'+(r?'transparent':'#000')+')';chips.style.maskImage=chips.style.webkitMaskImage=g}
  chips.addEventListener('scroll',fade);new ResizeObserver(fade).observe(chips);
  chips.addEventListener('wheel',function(e){e.preventDefault();chips.scrollLeft+=Math.abs(e.deltaX)>Math.abs(e.deltaY)?e.deltaX:e.deltaY},{passive:false});
  var from=null,dragged=false;
  chips.addEventListener('pointerdown',function(e){dragged=false;if(e.pointerType==='mouse'&&e.button===0)from=[e.clientX,chips.scrollLeft]});
  window.addEventListener('pointermove',function(e){if(!from)return;var d=e.clientX-from[0];if(Math.abs(d)>5)dragged=true;if(dragged)chips.scrollLeft=from[1]-d});
  window.addEventListener('pointerup',function(){from=null});
  chips.addEventListener('click',function(e){if(dragged){e.stopPropagation();e.preventDefault();dragged=false}},true);

  /* entry points */
  var head=document.querySelector('.btn-all-branches-maps');
  if(head){head.removeAttribute('onclick');head.title='Open branch map';head.querySelector('span').textContent='Map view';head.addEventListener('click',function(){openBranchMap()})}
  var card=document.querySelector('.branch-gps-map-card');if(card)card.setAttribute('onclick','openBranchMap()');
  document.querySelectorAll('.branch-card-item').forEach(function(el){var m=(el.getAttribute('onclick')||'').match(/'(\w+)'/);if(m)el.setAttribute('onclick',"openBranchMap('"+m[1]+"')")});
  var row=document.getElementById('profBranch');row=row&&row.closest('.pf-row');
  if(row){row.style.cursor='pointer';row.tabIndex=0;row.setAttribute('role','button');row.insertAdjacentHTML('beforeend','<span style="margin-left:auto;color:#33C759;font-weight:800;font-size:12px;white-space:nowrap">View map</span>');
    row.addEventListener('click',function(){openBranchMap('bole')});row.addEventListener('keydown',function(e){if(e.key==='Enter')openBranchMap('bole')})}
})();
