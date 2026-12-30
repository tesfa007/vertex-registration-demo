// Log In pressed while the page is still loading: customer-account.js opens the sign-in page as soon as it is there.
window.openMemberLoginScreen=()=>{window.vxWantLogin=true};
const $lc=id=>document.getElementById(id),lcS={solve:'pay',method:'red'};
function lcPay1(p,r,n){const i=r/1200,m=lcS.method;if(m==='flat')return p/n+p*i;if(m==='eq')return p/n+p*i;if(m==='io')return p*i;return i?p*i/(1-Math.pow(1+i,-n)):p/n}
function runCalc(){
const q=lcS.solve;document.querySelectorAll('#modalCalc .lc-row').forEach(e=>e.hidden=e.dataset.k===q);
const v=k=>+$lc('lc_'+k).value;let p=v('amt'),r=v('rate'),n=Math.floor(v('n'));const t=v('pay');
if(q==='amt'){const u=lcPay1(1,r,n);p=u>0?t/u:NaN}
if(q==='n'){n=NaN;if(lcS.method!=='io')for(let k=1;k<=1200;k++)if(lcPay1(p,r,k)<=t+1e-9){n=k;break}}
if(q==='rate'){let lo=0,hi=1000;if(lcPay1(p,0,n)>t+1e-9||lcPay1(p,hi,n)<t)r=NaN;else{for(let k=0;k<80;k++){const mid=(lo+hi)/2;lcPay1(p,mid,n)>t?hi=mid:lo=mid}r=lo}}
const ok=p>0&&r>=0&&n>=1&&n<=1200,i=r/1200,m=lcS.method;
const c=x=>x.toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}),etb=x=>'ETB '+c(x);
let bal=p,ti=0,first=0,yp=0,yi=0,rows='<table><thead><tr><th>No.</th><th>Payment</th><th>Principal</th><th>Interest</th><th>Balance</th></tr></thead><tbody>';
for(let k=1;ok&&k<=n;k++){const it=(m==='flat'?p:bal)*i;let pr=m==='io'?(k===n?p:0):m==='red'?lcPay1(p,r,n)-it:p/n;pr=Math.min(pr,bal);bal-=pr;ti+=it;yp+=pr;yi+=it;if(k===1)first=pr+it;
if(n>12&&k%12===1)rows+=`<tr class="lc-yr"><td colspan="5">Year ${(k+11)/12}</td></tr>`;
rows+=`<tr><td>${k}</td><td>${c(pr+it)}</td><td>${c(pr)}</td><td>${c(it)}</td><td>${c(bal<0.005?0:bal)}</td></tr>`;
if(n>12&&(k%12===0||k===n)){rows+=`<tr class="lc-sum"><td>Total</td><td>${c(yp+yi)}</td><td>${c(yp)}</td><td>${c(yi)}</td><td></td></tr>`;yp=yi=0}}
const share=ok?p/(p+ti)*100:0;
$lc('lcSplit').hidden=!ok;$lc('lcBar').style.width=share+'%';$lc('lcPP').textContent='Principal '+Math.round(share)+'%';$lc('lcIP').textContent='Interest '+(100-Math.round(share))+'%';
$lc('lcBig').textContent=!ok?'—':q==='amt'?etb(p):q==='n'?n+' months':q==='rate'?c(r)+'%':etb(first);
$lc('lcSub').textContent=!ok?'No result for these values':q==='amt'?'You can borrow':q==='n'?'Time to repay':q==='rate'?'Yearly interest rate':m==='eq'?'First month, then it falls':m==='io'?'Monthly, full amount due at the end':'Monthly payment';
$lc('lcI').textContent=ok?etb(ti):'—';$lc('lcT').textContent=ok?etb(p+ti):'—';$lc('lcSched').innerHTML=ok?rows+'</tbody></table>':''}
document.querySelectorAll('#modalCalc input').forEach(e=>(e.addEventListener('input',runCalc),e.addEventListener('focus',()=>e.select())));
document.querySelectorAll('#modalCalc [data-g] button').forEach(b=>b.addEventListener('click',()=>{const g=b.parentNode;lcS[g.dataset.g]=b.dataset.v;g.querySelectorAll('button').forEach(x=>x.classList.toggle('active',x===b));runCalc()}));
$lc('lcTog').addEventListener('click',()=>{const s=$lc('lcSched');s.hidden=!s.hidden;$lc('lcTog').textContent=(s.hidden?'Show':'Hide')+' repayment schedule';if(!s.hidden)s.scrollIntoView({block:'nearest',behavior:'smooth'})});
function openCalc(){runCalc();const d=$lc('modalCalc'),h=d.querySelector('.sacco-drawer-sheet');d.classList.add('active');
const r=d.getBoundingClientRect(),bar=document.querySelector('.status-bar-top'),k=r.height/d.offsetHeight||1;
const gap=bar?Math.max(0,(bar.getBoundingClientRect().bottom-r.top)/k):0;
h.style.height=h.style.maxHeight=(d.offsetHeight-gap)+'px';h.scrollTop=0}
function closeCalc(){$lc('modalCalc').classList.remove('active')}
