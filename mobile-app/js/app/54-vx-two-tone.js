(function(){
var ps=document.getElementById('phoneStage'); if(!ps)return;
var W='#FFFFFF',G='#F1F1F1',saved=new Map(),t,busy;
var st=document.createElement('style');document.head.appendChild(st);
var P='html body '+'#phoneStage'.repeat(24)+'.vx2';
st.textContent=P+' #vxAd{background:rgba(0,0,0,.6)!important}'+P+','+P+' :is(.stage-ambient-art,.gradient-sky,.sacco-dashboard-app){background:#fff!important}'
+P+' .sacco-dashboard-app::after{background:none!important}'
+P+' :is(.sacco-hero-card,.about-vertex-hero-card,#dashTabHome .sacco-service-item){background:#F1F1F1!important;border:0!important;box-shadow:none!important}'
+P+' .about-vertex-hero-card{padding:20px 16px!important;border-radius:26px!important}'
+P+' input.vx2-amt{background:transparent!important;border:0!important;box-shadow:none!important;outline:0!important}';
function rgba(s){var m=s.match(/[\d.]+/g);return m&&s.indexOf('rgb')===0?[+m[0],+m[1],+m[2],m[3]===undefined?1:+m[3]]:null}
function pale(c){if(!c||c[3]===0)return false;return Math.min(c[0],c[1],c[2])*c[3]+255*(1-c[3])>=222}
function under(e){for(var p=e.parentElement;p&&p!==ps;p=p.parentElement){var c=rgba(getComputedStyle(p).backgroundColor);if(c&&c[3]>.5)return (c[0]===241&&c[1]===241)?G:W}return W}
function restore(){}
function run(){
  if(busy)return;busy=1;
  var light=ps.dataset.theme==='light'||ps.classList.contains('vx-light');
  ps.classList.toggle('vx2',light);
  restore();
  if(light){
    ps.querySelectorAll('div,section,article,aside,header,footer,main,button,a,span,li,ul,ol,form,label,input,select,textarea').forEach(function(e){
      if(e.dataset.vx2Done)return;
      if(/island|status-bar|title-row|drawer-handle|drawer-header|section-header|tx-header|services-header|catalog-head|streak-header|mini-head|vx-dh|vx-head|vxa-head|vxp-head|vxr-head|vxr-ln-head|vxi-hd/.test(e.className)||e.id==='sheetNavBar'||e.closest('#vxAd,.vx-book,.sacco-drawer-title-row,.vx-dh,.vx-head,.vxa-head,.vxp-head,.vxr-head,.vxr-ln-head,#sheetNavBar')||(e.querySelector&&e.querySelector('.sacco-drawer-title,.sacco-drawer-close')))return;
      var s=getComputedStyle(e);
      if(e.tagName==='INPUT'&&parseFloat(s.fontSize)>=30){e.classList.add('vx2-amt');return}
      if(/^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName)&&e.closest('.vx-field'))return;
      if(s.backgroundImage!=='none')return;
      if(e.closest('.sacco-bottom-dock button,.sacco-floating-ai-btn'))return;
      var c=rgba(s.backgroundColor); if(!pale(c))return;
      var w=e.offsetWidth,h=e.offsetHeight; if(w<24||h<20)return;
      var isSheet=w>=ps.clientWidth*.95&&h>=300;
      if(isSheet&&c[3]<1)return;
      var col=isSheet?W:(under(e)===W?G:W);
      saved.set(e,e.style.cssText);
      e.dataset.vx2Done='1';e.style.setProperty('background-color',col,'important');
    });
  }
  setTimeout(function(){busy=0},0);
}
window.vxTwoTone=run;
/* two-tone scan disabled on load — handled natively by CSS */
})();
