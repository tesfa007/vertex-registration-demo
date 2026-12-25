/* white mode safety net: any dark surface left anywhere becomes white or Soft Silver */
(function(){
 var st=document.getElementById('phoneStage'),t,done=new Map();
 function dark(s){var m=s.match(/[\d.]+/g);if(!m)return false;var r=+m[0],g=+m[1],b=+m[2],a=m[3]===undefined?1:+m[3];
  if(a<.5||(r===21&&g===79&&b===75)||(r===12&&g===52&&b===51))return false;return .299*r+.587*g+.114*b<70}
 function set(e,k,v){e.style.setProperty(k,v,'important')}
 var P=document.createElement('style'),seen={},n=0;
 var _linesDone=false;
 function lines(){
  if(_linesDone||!st.classList.contains('vx-light'))return;_linesDone=true;
  var sc='html body '+'#phoneStage'.repeat(22)+'.vx-light';
  [st].concat([].slice.call(st.querySelectorAll('*'))).forEach(function(e){
   ['','::before','::after'].forEach(function(q){
    var u=getComputedStyle(e,q||null).backgroundImage;
    if(u.indexOf('data:image/svg')<0||!/stroke%3D%22%23(?!154F4B)/i.test(u))return;
    if(!q){e.style.setProperty('background-image',u.replace(/(stroke%3D%22%23)[0-9a-f]{6}/gi,'$1154F4B'),'important');return}
    var k=u+q; if(!seen[k]){seen[k]=++n;
     P.textContent+=sc+' [data-vxp'+n+']'+q+'{background-image:'+u.replace(/(stroke%3D%22%23)[0-9a-f]{6}/gi,'$1154F4B')+'!important;filter:none!important}';}
    e.setAttribute('data-vxp'+seen[k],'');
   });
  });
  P.textContent.length&&document.body.append(P);
 }
 function sweep(){
  lines();
  if(!st.classList.contains('vx-light')){done.forEach(function(v,e){v===null?e.removeAttribute('style'):e.setAttribute('style',v)});done.clear();return}
  st.querySelectorAll('*').forEach(function(e){
   if(e.dataset.vxsw)return;e.dataset.vxsw='1';if(e.closest('#vxAd,.vx-book,[data-vxbtn],svg,img,video,canvas,[class*="scan"],[id*="scan"],[class*="camera"],[class*="coin"],.sacco-ad-carousel-wrap'))return;
   var c=getComputedStyle(e),bg=dark(c.backgroundColor),gi=(c.backgroundImage.indexOf('url(')<0&&(c.backgroundImage.match(/rgba?\([^)]*\)/g)||[]).some(dark));
   if(!bg&&!gi)return;
   if(!done.has(e))done.set(e,e.getAttribute('style'));
   var nav=/dock|nav|appbar|sheet|modal|drawer|head|title-row/i.test(e.className);
   set(e,'background-color',nav?'#FFFFFF':'#F1F1F1'); if(gi)set(e,'background-image','none');
  });
 }
 /* sweep disabled on load to prevent main-thread freeze */
 window.vxSweep=sweep;
})();
