(function(){
if(typeof switchHeroCard!=='function'||typeof appState==='undefined')return;
function list(){return typeof CUSTOM_SAVING_ACCOUNTS!=='undefined'?CUSTOM_SAVING_ACCOUNTS:[]}
function picked(){var id=appState.dashboard.activeSavingsId;return list().filter(function(a){return a.id===id})[0]}
function money(v){return appState.dashboard.isBalanceHidden?'ETB ••••••':'ETB '+Number(v).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})}
var baseFull=window.heroAcctFull,baseRefresh=window.refreshDashboardBalances,baseSwitch=window.switchHeroCard;
function label(){var a=picked();return a?a.name.replace(/\s+Savings?$/i,''):'Savings'}
window.heroAcctFull=function(){var a=picked();return a&&appState.dashboard.activeHeroCard==='savings'?a.id:baseFull.apply(this,arguments)};
window.refreshDashboardBalances=function(){
  var r=baseRefresh.apply(this,arguments),a=picked(),pill=document.getElementById('heroTabSavings');
  if(pill&&pill.textContent!==label())pill.textContent=label();
  if(a&&appState.dashboard.activeHeroCard==='savings'){
    var set=function(id,t){var e=document.getElementById(id);if(e)e.textContent=t};
    set('dashHeroBalance',money(a.balance));set('dashHeroLabel',a.name);set('dashHeroSubText',a.rate);
    refreshHeroAcct();
  }
  return r;
};
window.switchHeroCard=function(type){
  var pill=document.getElementById('heroTabSavings'),all=list();
  if(type!=='savings'||appState.dashboard.activeHeroCard!=='savings'||!all.length)return baseSwitch(type);
  var from=pill.offsetWidth,i=all.indexOf(picked()),next=all[i+1];
  appState.dashboard.activeSavingsId=next?next.id:null;
  baseSwitch('savings');
  var to=pill.offsetWidth;
  if(pill.animate){
    pill.animate([{width:from+'px'},{width:to+'px'}],{duration:420,easing:'cubic-bezier(.34,1.4,.5,1)'});
    ['dashHeroBalance','dashHeroAcct'].forEach(function(id){var e=document.getElementById(id);if(e)e.animate([{opacity:0,transform:'translateY(8px)'},{opacity:1,transform:'none'}],{duration:320,easing:'ease-out'})});
  }
};
})();
