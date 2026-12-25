(function(){
  var receipt=document.getElementById('modalReceipt'); if(!receipt) return;
  function sheet(title,body,btn){
    var d=document.createElement('div');
    d.className='sacco-drawer-backdrop vxp';
    d.innerHTML='<div class="sacco-drawer-sheet"><div class="sacco-drawer-handle"></div><div class="sacco-drawer-title-row"><span class="sacco-drawer-title">'+title+'</span><button type="button" class="sheet-circle-btn" aria-label="Close">✕</button></div>'+body+'<div class="vxp-err" role="alert"></div><button type="button" class="vxp-go">'+btn+'</button></div>';
    receipt.parentElement.appendChild(d);
    d.close=function(){d.remove()};
    d.querySelector('.sheet-circle-btn').onclick=d.close;
    d.onclick=function(e){if(e.target===d)d.close()};
    d.addEventListener('keydown',function(e){if(e.key==='Enter')d.querySelector('.vxp-go').click()});
    requestAnimationFrame(function(){d.classList.add('active')});
    return d;
  }
  function askPassword(summary,done){
    var m=appState.member||(appState.member={}), first='';
    var saved='123456';
    var fp='<svg width="36" height="36" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" stroke-width="1.5"><path d="M5 6a9.5 9.5 0 0 1 14 0M3.5 14v-2a8.500 8.500 0 0 1 17 0v2M7 19c-.7-2-1-4-1-6.500a6 6 0 0 1 12 0c0 1.800-.6 2.800-1.800 2.800s-1.800-1-1.800-2.800a2.400 2.400 0 0 0-4.800 0c0 4 1.500 6.800 4.400 8.500M12 12.500c0 3 1.300 5.200 4 6"/></svg>';
    var keys=['1','2','3','4','5','6','7','8','9','⌫','0','fp'].map(function(k){
      if(k==='fp') return '<button type="button" data-k="fp" aria-label="Use fingerprint">'+fp+'</button>';
      if(k==='⌫') return '<button type="button" data-k="⌫" aria-label="Delete"><svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" stroke-width="1.6"><path d="M9 5h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-7-7zM11.500 9.500l5 5M16.500 9.500l-5 5"/></svg></button>';
      return '<button type="button" data-k="'+k+'"><b>'+k+'</b></button>';
    }).join('');
    var d=sheet('','<p class="vxp-sum"></p><div class="vxp-dots" aria-live="polite">'+'<i></i>'.repeat(6)+'</div><div class="vxp-pad">'+keys+'</div>','');
    var sum=d.querySelector('.vxp-sum'), err=d.querySelector('.vxp-err'), pin='';
    sum.textContent=summary; d.classList.add('vxp-lock'); document.getElementById('phoneStage').appendChild(d); d.querySelector('.sacco-drawer-title').textContent='Enter your PIN or use a fingerprint';
    d.querySelector('.vxp-go').remove();
    var homeFp=document.querySelector('#btnFingerprintUnlock svg'), padFp=d.querySelector('[data-k="fp"] svg');
    if(homeFp&&padFp){padFp.innerHTML=homeFp.innerHTML;padFp.setAttribute('viewBox',homeFp.getAttribute('viewBox'));padFp.setAttribute('stroke-width','1.8')}
    var dots=d.querySelector('.vxp-dots'), busy=false;
    d.querySelectorAll('.vxp-pad button').forEach(function(b,n){b.style.setProperty('--n',n)});
    function ok(){busy=true;dots.classList.add('ok');setTimeout(function(){if(d.isConnected){d.close();vxLoader.show();setTimeout(function(){done();setTimeout(vxLoader.hide,900)},900)}},450)}
    function bad(){dots.classList.remove('bad');void dots.offsetWidth;dots.classList.add('bad')}
    function paint(){d.querySelectorAll('.vxp-dots i').forEach(function(x,n){x.classList.toggle('on',n<pin.length)})}
    function press(k){
      if(busy) return;
      dots.classList.remove('bad');
      if(k==='⌫') pin=pin.slice(0,-1); else if(pin.length<6){pin+=k; err.textContent=''}
      paint();
      if(pin.length<6) return;
      var v=pin;
      setTimeout(function(){
        if(saved){ if(v===saved){ok();return} bad(); err.textContent='Wrong PIN. Try again.'; }
        else if(!first){ first=v; sum.textContent='Enter the same PIN again'; }
        else if(v===first){ m.pin=v; ok(); return; }
        else { first=''; sum.textContent=summary+' · choose a 6-digit PIN'; err.textContent='PINs did not match.'; }
        pin=''; paint();
      },150);
    }
    d.querySelector('.vxp-pad').onclick=function(e){var b=e.target.closest('button');if(!b)return;if(b.dataset.k!=='fp'){press(b.dataset.k);return}if(b.classList.contains('scan'))return;b.classList.add('scan');err.textContent='';setTimeout(function(){if(d.isConnected){dots.querySelectorAll('i').forEach(function(x){x.classList.add('on')});ok()}},900)};
    d.tabIndex=-1; setTimeout(function(){d.focus()},300);
    d.addEventListener('keydown',function(e){if(/^\d$/.test(e.key))press(e.key);else if(e.key==='Backspace')press('⌫')});
  }
  var deposit=window.executeDeposit;
  window.executeDeposit=function(){
    var a=document.getElementById('customDepositAmt'), ref=document.getElementById('depFtInput');
    var gw=selectedGateways.deposit, chapa=gw.prefix==='CH'||gw.name==='Chapa';
    if(!(parseInt(a.value)>0)||(!chapa&&ref.value.trim().length<4)) return deposit();
    askPassword('Deposit ETB '+Number(a.value).toLocaleString()+' via '+gw.name,function(){
      var before=appState.dashboard.transactions[0];
      deposit();
      setTimeout(function(){
        var t=appState.dashboard.transactions[0];
        if(t&&t!==before){openTxReceipt(t.id); if(ref)ref.value='';}
      },750);
    });
  };
  /* PIN + receipt for every action that needs member approval */
  var openRec=window.openTxReceipt;
  function showReceipt(id,head){
    openRec(id);
    receipt.style.zIndex=9998;
    receipt.querySelector('.rc-ok').textContent=head||'Transaction Successful';
    if(head) document.getElementById('recAmt').textContent=document.getElementById('recAmt').textContent.replace(/^[+-] /,'');
  }
  window.openTxReceipt=function(id){receipt.querySelector('.rc-ok').textContent='Transaction Successful';openRec(id)};
  function list(){return appState.dashboard.transactions}
  function record(o,replace,head){
    var t=Object.assign({id:'TXN-'+Date.now().toString().slice(-6),category:'savings',account:'Compulsory Savings',time:'Just now',method:'Vertex SACCO',ref:'VTX-'+Math.floor(1e7+Math.random()*9e7),status:'Completed',positive:false},o);
    if(replace) list()[0]=t; else list().unshift(t);
    try{refreshDashboardBalances()}catch(e){}
    showReceipt(t.id,head);
  }
  function etb(v){return 'ETB '+Number(v).toLocaleString()}
  function guard(name,plan){
    var run=window[name]; if(typeof run!=='function') return;
    window[name]=function(){
      var args=arguments, p=plan.apply(null,args);
      if(p===false) return;
      if(!p) return run.apply(null,args);
      if(document.querySelector('.vxp-lock')) return;
      askPassword(p.summary,function(){
        var before=list()[0], n=list().length;
        run.apply(null,args);
        setTimeout(function(){p.after(before,list().length>n)},p.wait||0);
      });
    };
  }
  guard('executeLoanDisbursement',function(){
    var v=parseInt(document.getElementById('loanRangeAmt').value,10)||1000;
    var f=document.getElementById('loanPayoutAcc'), acc=f.value, bank=(selectedGateways.loan||{}).prefix==='CB';
    if(!(bank?/^\d{13}$/:/^0[79]\d{8}$/).test(acc)){
      document.getElementById('loanPayoutErr').textContent=bank?'Enter the 13-digit account number':'Enter a 10-digit number starting 09 or 07';
      f.focus(); return false;
    }
    return {summary:'Send '+etb(v)+' to '+acc,wait:850,after:function(before){var t=list()[0];if(t!==before)showReceipt(t.id)}};
  });
  guard('submitOfficialLoanApp',function(){
    if(!activeSelectedLoan) return;
    return {summary:'Apply for '+activeSelectedLoan.title+', '+etb(activeLoanSelectedAmount),after:function(b,added){
      /* a request is not a payment: keep it out of transaction history */
      if(added){list().shift(); try{refreshDashboardBalances()}catch(e){}}
      showToast('Loan request sent. Awaiting credit committee review.');
    }};
  });
  guard('confirmMobileLoanPay',function(i){
    var ln=MOBILE_USER_LOANS[i]; if(!ln) return;
    var v=Math.min(loanLeft(ln),parseFloat((document.getElementById('payLoanAmtInp')||{}).value)||0);
    var ft=((document.getElementById('payLoanFtInp')||{}).value||'').trim();
    if(v<=0||!ft) return;
    var via=(document.getElementById('payLoanBankLabel')||{}).textContent||'Vertex SACCO';
    return {summary:'Repay '+etb(v)+' on '+ln.id,after:function(b,added){
      record({title:'Loan repayment ('+ln.id+')',category:'loans',account:'Loan '+ln.id,amount:v,ref:ft,method:via},added);
    }};
  });
  guard('submitSavingsApplication',function(){
    var pl=SAVINGS_PLANS[activeSavingsPlanId]; if(!pl) return;
    var v=parseFloat((document.getElementById('savingsInitialDeposit')||{}).value)||pl.minDeposit;
    return {summary:'Open '+pl.name,after:function(){
      CUSTOM_SAVING_ACCOUNTS[0].balance=0; renderCustomSavingsCards();
      document.getElementById('succSavInitialBal').textContent='ETB 0.00 (deposit '+etb(v)+' to start)';
      showToast('Account opened. Make your first deposit to start saving.');
    }};
  });
  guard('submitNewSavingSheet',function(){
    var type=((document.getElementById('newSavTypeInp')||{}).value||"Women's Savings").split(' (')[0];
    return {summary:'Open '+type,after:function(){
      CUSTOM_SAVING_ACCOUNTS[0].balance=0; renderCustomSavingsCards();
      showToast(type+' opened. Make your first deposit to start saving.');
    }};
  });
  guard('withdrawAffiliateCommissions',function(){
    var v=affiliateCommissionsBalance; if(!(v>0)) return;
    return {summary:'Withdraw '+etb(v)+' commission to savings',after:function(){record({title:'Affiliate commission',amount:v,positive:true})}};
  });
  document.addEventListener('click',function(e){
    var b=e.target.closest&&e.target.closest('#manageAccSheet button'); if(!b) return;
    var code=b.getAttribute('onclick')||'';
    if(!/splice|Frozen/.test(code)) return;
    e.preventDefault(); e.stopImmediatePropagation();
    var run=b.onclick;
    askPassword(b.textContent.trim(),function(){run.call(b)});
  },true);
  function sendMoney(name){
    var MEMBERS=[['Aster Bekele','VTX0018852','1000100018852','Bole Main'],['Dawit Alemu','VTX0018867','1000100018867','Kazanchis'],['Hana Girma','VTX0018903','1000100018903','Piassa'],['Kebede Tadesse','VTX0018915','1000100018915','Megenagna'],['Abel Kassa','VTX0018930','1000100018930','Mexico Square'],['Blen Mekonnen','VTX0018944','1000100018944','Bole Main']];
    var d=sheet('Transfer','<input class="vxp-to" placeholder="Name, member ID or account number" aria-label="Recipient" autocomplete="off"><vxt-found aria-live="polite"></vxt-found><input class="vxp-amt" inputmode="numeric" maxlength="9" placeholder="Amount (ETB)" aria-label="Amount"><p class="vxp-sum"></p>','Transfer');
    d.classList.add('vxt');
    var to=d.querySelector('.vxp-to'), am=d.querySelector('.vxp-amt'), err=d.querySelector('.vxp-err'), found=d.querySelector('vxt-found'), go=d.querySelector('.vxp-go'), picked=null;
    var bal=appState.dashboard.savingsBalance;
    d.querySelector('.vxp-sum').textContent='Available: ETB '+bal.toLocaleString();
    function node(tag,text){var e=document.createElement(tag);if(text)e.textContent=text;return e}
    function avatar(m){
      var first=m[0].split(' ')[0], src='';
      document.querySelectorAll('#vxQuick .vx-person').forEach(function(p){var n=p.querySelector('.vx-name'),i=p.querySelector('img');if(i&&n&&n.textContent===first)src=i.src});
      var a=node('vxt-av',src?'':m[0].split(' ').map(function(w){return w[0]}).join(''));
      if(src){var i=node('img');i.src=src;i.alt='';a.appendChild(i)}
      return a;
    }
    function card(m,selected){
      var c=node('vxt-card'), info=node('vxt-info');
      info.appendChild(node('vxt-name',m[0]));
      info.appendChild(node('vxt-meta',m[1]+', '+m[3]));
      info.appendChild(node('vxt-meta','Account '+m[2]));
      c.appendChild(avatar(m)); c.appendChild(info); c.appendChild(node('vxt-tag',selected?'✓':'Select'));
      c.tabIndex=0; c.setAttribute('role','button');
      c.setAttribute('aria-label',(selected?'Change recipient ':'Select ')+m[0]);
      if(selected)c.className='on';
      c.onclick=function(){if(selected){picked=null;to.value='';show([]);to.focus()}else pick(m);check()};
      c.onkeydown=function(e){if(e.key==='Enter'||e.key===' '){e.preventDefault();e.stopPropagation();c.onclick()}};
      return c;
    }
    function show(list){found.textContent='';list.forEach(function(m){found.appendChild(card(m,false))})}
    function pick(m){picked=m;to.value=m[0];found.textContent='';found.appendChild(card(m,true));check()}
    function search(){
      var q=to.value.trim().toLowerCase(), digits=q.replace(/\s/g,'');
      picked=null; show([]);
      if(q.length<2){check();return}
      var exact=MEMBERS.filter(function(m){return m[1].toLowerCase()===digits||m[2]===digits||m[0].toLowerCase()===q})[0];
      if(exact){pick(exact);return}
      var list=MEMBERS.filter(function(m){
        if(/^\d+$/.test(digits)) return digits.length>=4&&(m[2].indexOf(digits)===0||m[1].slice(3).indexOf(digits)>-1);
        return m[1].toLowerCase().indexOf(digits)===0||(' '+m[0].toLowerCase()).indexOf(' '+q)>-1;
      }).slice(0,3);
      if(list.length)show(list); else found.appendChild(node('vxt-none','No member found. Check the name, ID or account number.'));
      check();
    }
    function check(){
      var v=parseInt(am.value,10)||0;
      err.textContent=v>bal?'Not enough savings balance.':'';
      go.disabled=!(picked&&v>0&&v<=bal);
    }
    to.oninput=search;
    am.oninput=function(){am.value=am.value.replace(/\D/g,'');check()};
    go.onclick=function(){
      var v=parseInt(am.value,10)||0;
      if(!picked||v<=0||v>bal) return;
      var who=picked[0], acc=picked[2];
      d.close();
      askPassword('Transfer ETB '+v.toLocaleString()+' to '+who,function(){
        appState.dashboard.savingsBalance-=v;
        var t={id:'TXN-'+Date.now().toString().slice(-6),title:'Transfer to '+who,category:'savings',account:'Compulsory Savings',amount:v,time:'Just now',method:'Vertex Transfer to '+acc,ref:'VTX-'+Math.floor(1e7+Math.random()*9e7),status:'Completed',positive:false};
        appState.dashboard.transactions.unshift(t);
        refreshDashboardBalances();
        openTxReceipt(t.id);
      });
    };
    check();
    var preset=name&&MEMBERS.filter(function(m){return m[0].split(' ')[0]===name})[0];
    if(preset)pick(preset);
  }
  document.addEventListener('click',function(e){
    var b=e.target.closest&&e.target.closest('#vxQuick .vx-person');
    if(!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    var n=b.querySelector('.vx-name'), isNew=b.querySelector('.vx-av.new');
    sendMoney(isNew||!n?'':n.textContent);
  },true);
})();
