(function(){
  var root=document.getElementById('vxMap');if(!root)return;
  var stage=root.querySelector('.stage'),g=root.querySelector('svg.geo g'),NS='http://www.w3.org/2000/svg';
  var calm=matchMedia('(prefers-reduced-motion: reduce)').matches;
  root.querySelectorAll('polyline[stroke^="var"]').forEach(function(p){p.setAttribute('pathLength','100')});
  root.querySelectorAll('polyline[stroke="var(--major)"]').forEach(function(p,i){
    var f=p.cloneNode();f.setAttribute('stroke','none');f.setAttribute('class','fx-flow');f.style.animationDelay=(-i*.73)+'s';g.appendChild(f)});
  stage.insertAdjacentHTML('beforeend','<i class="fx-wave"></i>');

  function xy(k){var c=VERTEX_BRANCH_COORDINATES[k];return [(c.lng-38.73)*11000,(9.055-c.lat)*11100]}
  var last=null,layer=document.createElementNS(NS,'g'),raf=0,timer=0;root.querySelector('svg.over g').appendChild(layer);
  function clear(){cancelAnimationFrame(raf);clearTimeout(timer);layer.innerHTML=''}
  function route(a,b){clear();if(!a||a===b||calm)return;
    var p=xy(a),q=xy(b),cx=(p[0]+q[0])/2+(q[1]-p[1])*.28,cy=(p[1]+q[1])/2-(q[0]-p[0])*.28,pts=[];
    for(var i=0;i<=60;i++){var t=i/60,u=1-t;pts.push([u*u*p[0]+2*u*t*cx+t*t*q[0],u*u*p[1]+2*u*t*cy+t*t*q[1]])}
    ['fx-glow','fx-route'].forEach(function(c){var l=document.createElementNS(NS,'polyline');l.setAttribute('points',pts.join(' '));l.setAttribute('pathLength','100');l.setAttribute('class',c);layer.appendChild(l)});
    var dot=document.createElementNS(NS,'circle');dot.setAttribute('class','fx-comet');dot.setAttribute('r','9');layer.appendChild(dot);
    var t0=performance.now();
    raf=requestAnimationFrame(function step(n){var t=Math.min(1,Math.max(0,(n-t0)/900)),pt=pts[Math.round(t*60)];dot.setAttribute('cx',pt[0]);dot.setAttribute('cy',pt[1]);
      if(t<1)raf=requestAnimationFrame(step);else timer=setTimeout(clear,1600)});
  }
  function moved(){var on=root.querySelector('.chips button.on');if(!on)return;var k=on.dataset.k;if(k!==last){route(last,k);last=k}}
  root.addEventListener('click',function(e){if(e.target.closest('[data-k]'))setTimeout(moved,0)},true);
  root.querySelector('input').addEventListener('input',function(){setTimeout(moved,0)});

  var open=window.openBranchMap,off=0;
  window.openBranchMap=function(k){
    open(k);if(!root.classList.contains('active'))return;clear();
    root.querySelectorAll('.pin').forEach(function(e,i){e.style.setProperty('--d',(.55+i*.13)+'s')});
    root.querySelectorAll('.chips button').forEach(function(e,i){e.style.setProperty('--d',(.35+i*.07)+'s')});
    var on=root.querySelector('.chips button.on');if(on)last=on.dataset.k;
    root.classList.remove('fx');void root.offsetWidth;root.classList.add('fx');
    clearTimeout(off);off=setTimeout(function(){root.classList.remove('fx')},2400);
  };
})();
