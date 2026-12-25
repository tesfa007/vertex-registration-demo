function vxShowRegReceipt(gw,chapa,txt){
  var sheet=document.getElementById('modalReceipt');
  var $=function(id){return document.getElementById(id)};
  var num=Date.now().toString().slice(-8),now=new Date();
  var amount=Number(txt('payRevTotal').replace(/[^0-9.]/g,''))||0;
  var t={id:'TXN-'+num,title:'Membership registration',category:'fee',positive:false,amount:amount,method:gw.name,
    ref:chapa?'':txt('regPayAccount'),account:'',at:now};
  window.vxRegReceipt={t:t,me:txt('payRevName')};
  var account=$('recAccount'),ledger=account.previousElementSibling,ok=sheet.querySelector('.rc-ok');
  var old={ledger:ledger.textContent,ok:ok.textContent,parent:sheet.parentNode,next:sheet.nextSibling,z:sheet.style.zIndex};
  var fit=document.createElement('style'),P='html body #phoneStage#phoneStage#phoneStage #modalReceipt ';
  fit.textContent=P+'.rc-hero{padding:0 0 10px!important;margin:0!important}'+P+'.rc-check{margin-bottom:6px!important}'+P+'.rc-row{padding:9px 0!important}'+P+'.rc-rows{margin-bottom:10px!important;flex:none!important}'+P+'.btn-sheet-submit{margin:0!important;flex:none!important;min-height:46px!important;height:46px!important}';
  document.head.appendChild(fit);
  ok.textContent='Payment Successful';
  $('recAmt').textContent='ETB '+amount.toLocaleString('en-US',{minimumFractionDigits:2});
  $('recTitle').textContent=t.title;
  $('recId').textContent=t.id;
  $('recMethod').textContent=gw.name;
  $('recRef').textContent=t.ref||'Chapa checkout';
  $('recTime').textContent=window.receiptWhen(t);
  ledger.textContent='Paid to';
  account.textContent=chapa?'Vertex SACCO Ltd':txt('bankPayAccNum');
  var next=document.createElement('button');
  next.type='button';next.className='btn-sheet-submit';next.textContent='Continue';
  next.style.cssText='padding:11px';
  var dl=sheet.querySelector('[onclick="downloadReceipt()"]'),bar=document.createElement('div');
  bar.style.cssText='display:flex;flex-direction:column;gap:8px;flex:none';
  var dlStyle=dl.getAttribute('style');
  dl.style.setProperty('position','static','important');next.style.setProperty('position','static','important');
  dl.parentNode.insertBefore(bar,dl);bar.append(dl,next);
  document.getElementById('phoneStage').appendChild(sheet);
  sheet.style.zIndex=2147483000;
  var close=window.closeTxReceipt;
  function done(){
    fit.remove();window.closeTxReceipt=close;window.vxRegReceipt=null;
    sheet.classList.remove('active');dl.setAttribute('style',dlStyle);bar.parentNode.insertBefore(dl,bar);bar.remove();
    ledger.textContent=old.ledger;ok.textContent=old.ok;sheet.style.zIndex=old.z;
    old.parent.insertBefore(sheet,old.next);
    openStepSheet('stepPassword');
  }
  window.closeTxReceipt=done;
  next.onclick=done;
  sheet.classList.add('active');
}
function vxPayReceipt(){
  if(document.getElementById('vxReceiptHost'))return;
  var stage=document.getElementById('phoneStage'),light=stage.classList.contains('vx-light')||stage.dataset.theme==='light';
  var txt=function(id){var e=document.getElementById(id);return e?(e.value||e.textContent).trim():''};
  var gw=selectedGateways.reg||{name:'Telebirr SuperApp',prefix:'TB'};
  var chapa=gw.prefix==='CH'||gw.name==='Chapa';
  var rows=[['Applicant',txt('payRevName')],['Paid with',gw.name],
    [chapa?'Checkout':'Number / reference',chapa?'Chapa':txt('regPayAccount')],['Paid to',chapa?'Vertex SACCO Ltd':txt('bankPayAccNum')],
    ['Date',new Date().toLocaleString('en-GB',{dateStyle:'medium',timeStyle:'short'})],
    ['Receipt no.',(gw.prefix||'TB')+'-'+Date.now().toString().slice(-8)]];
  var host=document.createElement('div');host.id='vxReceiptHost';
  host.style.cssText='position:absolute;inset:0;z-index:2147483647;border-radius:inherit;overflow:hidden';
  var r=host.attachShadow({mode:'open'});
  r.innerHTML='<style>*{box-sizing:border-box;margin:0;font-family:"Space Grotesk",system-ui,sans-serif}'
  +'.w{height:100%;overflow:auto;display:flex;flex-direction:column;padding:56px 22px 26px;background:'+(light?'#fff;color:#0F2E2C':'#070F08;color:#fff')+'}'
  +'.c{margin:auto;text-align:center}.s{width:76px;height:76px;margin:0 auto 22px;border-radius:50%;border:6px solid rgba(98,240,137,.2);border-top-color:#2FBF66;animation:t .8s linear infinite}@keyframes t{to{transform:rotate(360deg)}}'
  +'.ok{width:64px;height:64px;margin:0 auto 12px;border-radius:50%;background:#154F4B;color:#62F089;font-size:32px;line-height:64px;text-align:center;flex:none}'
  +'h2{font-size:22px;text-align:center}p{font-size:13px;opacity:.65;margin-top:6px;text-align:center}'
  +'.t{margin:18px 0;border-radius:20px;padding:8px 18px 16px;border:1px solid rgba(98,240,137,.25);background:'+(light?'#F6F9F8':'#0E1D1B')+'}'
  +'.r{display:flex;justify-content:space-between;gap:14px;padding:12px 0;border-bottom:1px dashed rgba(128,150,145,.4);font-size:13px}.r span{opacity:.65;white-space:nowrap}.r b{text-align:right;overflow-wrap:anywhere}'
  +'.a{display:flex;justify-content:space-between;align-items:baseline;padding-top:14px}.a b{font-size:30px}'
  +'button{margin-top:auto;flex:none;border:0;border-radius:99px;padding:18px;background:#154F4B;color:#fff;font-size:15px;font-weight:700;cursor:pointer}'
  +'@media(prefers-reduced-motion:reduce){.s{animation-duration:2.4s}}</style>'
  +'<div class="w" aria-live="polite"><div class="c"><div class="s"></div><h2 id="h">Processing payment</h2><p id="m">Connecting…</p></div></div>';
  stage.appendChild(host);
  var m=r.getElementById('m');m.textContent='Connecting to '+gw.name+'…';
  setTimeout(function(){m.textContent='Checking your payment…'},1100);
  setTimeout(function(){host.remove();vxShowRegReceipt(gw,chapa,txt)},2400);
}
