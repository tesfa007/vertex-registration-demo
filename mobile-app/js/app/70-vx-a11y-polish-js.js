(function(){
var stage=document.getElementById('phoneStage');if(!stage)return;
var reduce=matchMedia('(prefers-reduced-motion: reduce)');
function set(e,k,v){if(e.getAttribute(k)!==v)e.setAttribute(k,v)}
function all(s,r){return Array.prototype.slice.call((r||stage).querySelectorAll(s))}
function clean(t){return (t||'').replace(/\s+/g,' ').trim()}
var names={fanInput:'Fayda number (FAN)',phoneInput:'Phone number',pass1:'Password',pass2:'Confirm password',loginPass:'Password',regName:'Full name',regGender:'Gender',regDob:'Date of birth',regOcc:'Occupation',regSubcity:'Sub-city or zone',nomName:'Nominee full name',nomRel:'Nominee relationship',nomPhone:'Nominee phone number',customSavingsInput:'Monthly savings in ETB',sigInput:'Signature: type your full name',depFtInput:'Transaction reference',loanRangeAmt:'Loan amount',loanRangeMonths:'Loan term in months',loanAmtSlider:'Loan amount',redeemCouponInput:'Invite code',aiChatInput:'Message to Vertex AI'};
function labels(){all('input,select,textarea').forEach(function(f){
 if(f.type==='hidden'||f.getAttribute('aria-label')||(f.labels&&f.labels.length))return;
 var n=names[f.id];
 if(!n&&/^[fp][1-6]$/.test(f.id))n='Code digit '+f.id.slice(1)+' of 6';
 if(!n){var w=f.parentElement,p=w&&w.previousElementSibling;n=clean(p&&p.textContent)||clean(f.placeholder)||clean(w&&w.textContent).slice(0,60)}
 if(n)f.setAttribute('aria-label',n)})}
var errN=0;
function errors(){all('.sheet-err-msg').forEach(function(m){
 if(!m.id)m.id='vxaErr'+(++errN);set(m,'role','alert');
 var p=m.previousElementSibling,hops=0;while(p&&hops<3&&!p.querySelector('input,select')){p=p.previousElementSibling;hops++}
 if(!p)return;var shown=getComputedStyle(m).display!=='none';
 all('input,select',p).forEach(function(f){if(shown){set(f,'aria-invalid','true');set(f,'aria-describedby',m.id)}else if(f.getAttribute('aria-describedby')===m.id){f.removeAttribute('aria-invalid');f.removeAttribute('aria-describedby')}})})}
function controls(){
 all('[onclick]').forEach(function(e){
  if(/^(BUTTON|A|INPUT|SELECT|LABEL)$/.test(e.tagName)||/backdrop/.test(e.getAttribute('class')||'')||/event\.target/.test(e.getAttribute('onclick'))||e.querySelector('button,a,input'))return;
  if(!e.hasAttribute('role'))e.setAttribute('role','button');if(!e.hasAttribute('tabindex'))e.tabIndex=0});
 var coin=stage.querySelector('.hero-coin-container');if(coin)set(coin,'aria-label','Flip the Vertex SACCO coin');
 var dock={Home:'Home',Accounts:'Accounts',Loans:'Loans',Profile:'Profile'};
 Object.keys(dock).forEach(function(k){var b=document.getElementById('dockBtn'+k);if(!b)return;set(b,'aria-label',dock[k])});
 all('[onclick^="selectPaymentGateway"],[onclick^="selectLoanPayBank"]').forEach(function(b){var m=b.getAttribute('onclick').match(/\((?:'(?:deposit|loan|reg)'|this),\s*'([^']+)'/);if(m)set(b,'aria-label',m[1])});
 all('.ad-page-dot').forEach(function(d,i){set(d,'aria-label','Show banner '+(i+1));if(!/^(BUTTON)$/.test(d.tagName)){set(d,'role','button');d.tabIndex=0}});
 all('.sacco-icon-btn,#dashHomeBackBtn,#accEyeBtn,[onclick^="switchHeroCard"],[onclick^="copyHeroAccount"],[onclick="openProfileEdit()"],.pf-idchip').forEach(function(b){
  if(b.classList.contains('vxa-hit')||b.classList.contains('sacco-floating-ai-btn'))return;
  var c=getComputedStyle(b,'::after').content;if(c!=='none'&&c!=='normal')return;
  if(getComputedStyle(b).position==='static')b.style.position='relative';b.classList.add('vxa-hit')})}
function fab(){var f=document.getElementById('saccoFloatingAiBtn'),app=stage.querySelector('.sacco-dashboard-app');if(!f||!app||!app.classList.contains('non-home'))return;
 var v=app.classList.contains('vxa-profile')?null:{top:'14px',bottom:'auto',left:'auto',right:'112px',width:'36px',height:'36px'};
 if(v){for(var k in v)if(f.style.getPropertyValue(k)!==v[k]||f.style.getPropertyPriority(k)!=='important')f.style.setProperty(k,v[k],'important');f.vxaMoved=true}
 else if(f.vxaMoved){['top','bottom','left','right','width','height'].forEach(function(k){f.style.removeProperty(k)});f.vxaMoved=false}}
function states(){
 fab();
 all('.vxe-f').forEach(function(e){if(!e.vxaLine){e.style.setProperty('border','1px solid var(--p-line)','important');e.vxaLine=true}});
 all('.sacco-dock-tab[id]').forEach(function(b){if(b.classList.contains('active'))set(b,'aria-current','page');else b.removeAttribute('aria-current')});
 all('.gateway-opt,.vx-chip,.vx-opt,.sacco-amt-chip,.video-select-card,[onclick^="selectLoanPayBank"]').forEach(function(b){set(b,'aria-pressed',String(b.classList.contains('active')||b.classList.contains('selected')))})}
/* 12px floor for captions */
function floor(r){var small=[];var f=all('input:not([type=range]):not([type=checkbox]):not([type=radio]),select,textarea',r).filter(function(e){return parseFloat(getComputedStyle(e).fontSize)<16});f.forEach(function(e){e.style.setProperty('font-size','16px','important')});[r].concat(all('*',r)).forEach(function(e){
 if(e.vxaSized||e instanceof SVGElement||/^(STYLE|SCRIPT|OPTION)$/.test(e.tagName))return;
 for(var n=e.firstChild;n;n=n.nextSibling)if(n.nodeType===3&&n.nodeValue.trim()){var z=parseFloat(getComputedStyle(e).fontSize);if(z>0&&z<12&&!/sacco-greeting-sub/.test(e.getAttribute('class')||''))small.push(e);e.vxaSized=true;return}});
 small.forEach(function(e){e.style.setProperty('font-size','12px','important')})}
/* layers: closed ones are inert; the top open one traps focus */
var stack=[],openers=new Map(),madeInert=new Set(),titleN=0;
var initial=new WeakSet(all('*',document.body));
var bio=document.getElementById('modalBiometricPrompt');
function layers(){return all('.sacco-drawer-backdrop,#sheetBackdrop').concat(bio?[bio]:[])}
/* a window on a page that is not shown covers nothing, so it must not block the page that is shown */
function isOpen(l){if(!l.getClientRects().length)return false;if(l.id==='modalBiometricPrompt')return l.classList.contains('active');var s=getComputedStyle(l);return s.display!=='none'&&s.pointerEvents!=='none'}
function isDash(l){var d=document.getElementById('paneStepDashboard');return l.id==='sheetBackdrop'&&d&&!d.hidden&&getComputedStyle(d).display!=='none'}
function sync(){
 var ls=layers(),open=ls.filter(isOpen);
 var closing=stack.filter(function(l){return open.indexOf(l)<0});
 stack=stack.filter(function(l){return open.indexOf(l)>=0});
 var opened=open.filter(function(l){return stack.indexOf(l)<0});
 opened.forEach(function(l){openers.set(l,document.activeElement);stack.push(l)});
 var top=stack[stack.length-1],want=new Set();
 ls.forEach(function(l){if(open.indexOf(l)<0)want.add(l)});
 var intro=document.getElementById('introView');if(top&&isDash(top)){if(intro)want.add(intro)}else for(var n=top;n&&n!==document.body;n=n.parentElement)Array.prototype.forEach.call(n.parentElement.children,function(s){
  if(s!==n&&initial.has(s)&&!/^(STYLE|SCRIPT)$/.test(s.tagName)&&s.id!=='saccoToast'&&!s.contains(top))want.add(s)});
 madeInert.forEach(function(e){if(!want.has(e)){e.inert=false;madeInert.delete(e)}});
 want.forEach(function(e){if(!e.inert){e.inert=true;madeInert.add(e)}});
 ls.forEach(function(l){var box=l.firstElementChild;if(!box||isDash(l))return;set(box,'role','dialog');set(box,'aria-modal','true');if(!box.hasAttribute('tabindex'))box.tabIndex=-1;
  var t=box.querySelector('.sacco-drawer-title,#sheetTitle,.notif-popout-title,h1,h2,h3');if(t){if(!t.id)t.id='vxaTitle'+(++titleN);set(box,'aria-labelledby',t.id)}});
 closing.forEach(function(l){var o=openers.get(l);if(o&&o.isConnected&&o!==document.body&&!o.closest('[inert]'))o.focus({preventScroll:true})});
 if(opened.indexOf(top)>=0&&!isDash(top))setTimeout(function(){if(stack[stack.length-1]===top&&!top.contains(document.activeElement)&&top.firstElementChild)top.firstElementChild.focus({preventScroll:true})},350);
 var app=stage.querySelector('.sacco-dashboard-app'),pf=document.getElementById('dashTabProfile');
 if(app&&pf)app.classList.toggle('vxa-profile',pf.getClientRects().length>0)}
function motion(){if(!reduce.matches)return;all('video').forEach(function(v){if(!v.paused&&v.readyState>1)v.pause()});
 document.getAnimations().forEach(function(a){try{if(a.effect&&a.effect.getTiming().iterations===Infinity)a.pause()}catch(x){}})}
document.addEventListener('playing',function(e){if(reduce.matches&&e.target.tagName==='VIDEO')e.target.pause()},true);
document.addEventListener('keydown',function(e){
 if(e.key==='Escape'){var top=stack[stack.length-1];if(!top||isDash(top))return;
  var b=all('[onclick^="close"]',top).filter(function(x){return x!==top&&x.getClientRects().length})[0]||top.querySelector('.sheet-circle-btn');
  if(b){e.preventDefault();b.click()}return}
 if((e.key==='Enter'||e.key===' ')&&!e.defaultPrevented){var t=e.target;if(t.getAttribute&&t.getAttribute('role')==='button'&&t.tagName!=='BUTTON'&&!t.onkeydown){e.preventDefault();t.click()}}});
var last=0;
document.addEventListener('scroll',function(e){var m=e.target;if(m.id!=='dashMainScroll')return;var f=document.getElementById('saccoFloatingAiBtn'),app=stage.querySelector('.sacco-dashboard-app');
 if(f&&app)f.classList.toggle('vxa-away',app.classList.contains('vxa-profile')&&m.scrollTop>last&&m.scrollTop>40);last=m.scrollTop},true);
var t1=null,t2=null,fresh=[stage];
function light(){t1=null;sync();errors();states();motion()}
function heavy(){t2=null;var roots=fresh;fresh=[];labels();controls();roots.forEach(function(r){if(r.isConnected)floor(r)});light()}
function later(){if(!t2)t2=setTimeout(heavy,250)}
new MutationObserver(function(list){var relevant=false;
 list.forEach(function(m){
  if(m.type==='childList'){m.addedNodes.forEach(function(n){if(n.nodeType===1&&!(n instanceof SVGElement)){fresh.push(n);later()}});return}
  var t=m.target,c=t.getAttribute('class')||'';
  if(m.attributeName!=='style'||/sheet-err-msg|backdrop|pane|prof-/.test(c))relevant=true});
 if(relevant&&!t1)t1=setTimeout(light,60)}).observe(stage,{subtree:true,childList:true,attributes:true,attributeFilter:['class','style','hidden']});
if(bio)new MutationObserver(function(){if(!t1)t1=setTimeout(light,60)}).observe(bio,{attributes:true,attributeFilter:['class']});
document.addEventListener('transitionend',function(e){if(/backdrop/.test(e.target.getAttribute&&e.target.getAttribute('class')||'')&&!t1)t1=setTimeout(light,60)},true);
setTimeout(heavy,0);
})();
