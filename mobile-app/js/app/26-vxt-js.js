(function(){
  var reduce=window.matchMedia&&matchMedia('(prefers-reduced-motion:reduce)').matches;
  var out=document.getElementById('vxiOut'),outS=document.getElementById('vxiOutS'),lv=document.getElementById('vxiLv'),lvS=document.getElementById('vxiLvS'),sp=document.getElementById('vxiSpark'),ringF=document.getElementById('vxiRingF');
  if(!out||!lv)return;
  var busy=false;
  function num(t){return parseFloat(String(t).replace(/[^0-9.]/g,''))||0}
  function fmt(n){return Math.round(n).toLocaleString('en-US')}
  function countUp(el,idx){
    var tn=el.childNodes[idx];if(!tn||tn.nodeType!==3||reduce)return;
    var m=tn.nodeValue.match(/^(.*?)([0-9][0-9,]*(?:\.[0-9]+)?)(.*)$/);if(!m)return;
    var to=num(m[2]),t0=performance.now(),dec=(m[2].split('.')[1]||'').length,pre=m[1],post=m[3];
    (function f(t){var k=Math.min(1,(t-t0)/1100),e=1-Math.pow(1-k,3),v=to*e;
      tn.nodeValue=pre+(dec?v.toLocaleString('en-US',{minimumFractionDigits:dec,maximumFractionDigits:dec}):fmt(v))+post;
      if(k<1)requestAnimationFrame(f)})(t0)
  }
  function enhOut(){
    if(busy)return;busy=true;
    var now=num((outS.textContent.match(/Now ETB ([0-9,.]+)/)||[])[1]),mo=(outS.textContent.match(/\+ETB ([0-9,.]+)\/mo/)||[])[1];
    if(mo&&!outS.querySelector('b'))outS.innerHTML='Now ETB '+fmt(now)+' &middot; <b>+ETB '+mo.replace(/\.\d+$/,'')+'</b>/mo';
    if(sp&&!sp.querySelector('.vxt-pulse')){var c=document.createElementNS('http://www.w3.org/2000/svg','circle');c.setAttribute('class','vxt-pulse');c.setAttribute('cx','75');c.setAttribute('cy','6');c.setAttribute('r','3');sp.appendChild(c)}
    countUp(out,0);
    setTimeout(function(){busy=false},80)
  }
  var bar=document.createElement('div');bar.className='vxt-bar';bar.innerHTML='<i></i>';
  lvS.parentNode.appendChild(bar);
  function enhLv(){
    var off=parseFloat(ringF.style.strokeDashoffset);if(isNaN(off))off=113;
    var frac=Math.max(.04,Math.min(1,1-off/113));
    bar.firstChild.style.width=(frac*100).toFixed(0)+'%'
  }
  new MutationObserver(enhOut).observe(out,{childList:true});
  new MutationObserver(enhOut).observe(outS,{childList:true,characterData:true});
  if(sp)new MutationObserver(function(){if(!sp.querySelector('.vxt-pulse'))enhOut()}).observe(sp,{childList:true});
  new MutationObserver(enhLv).observe(ringF,{attributes:true,attributeFilter:['style']});
  enhOut();enhLv();
})();
