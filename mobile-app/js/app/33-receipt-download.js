(function(){
  function stamp(t){ return t.at || (t.at = new Date()); }
  function when(t){
    var v=t.time||t.date;
    if (v && v !== 'Just now' && !t.at) return v;
    return stamp(t).toLocaleString('en-GB',{day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit',hour12:true});
  }
  window.receiptWhen = when;
  var F400=new FontFace('RcSG','url(assets/app/woff2-65fd17fc.woff2)',{weight:'400'});document.fonts.add(F400);F400.load();
  var F700=new FontFace('RcSG','url(assets/app/woff2-35f8aec5.woff2)',{weight:'700'});document.fonts.add(F700);F700.load();
  var FET=new FontFace('RcET','url(assets/app/woff2-48b99d79.woff2)',{weight:'500'});document.fonts.add(FET);FET.load();
  var A={logo:'assets/app/png-ce170476.png',seal:'assets/app/png-a3dedbff.png'};
  function img(src){return new Promise(function(ok,no){var i=new Image();i.onload=function(){ok(i)};i.onerror=no;i.src=src})}
  function money(n){return 'ETB '+Number(n).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})}
  function words(n){
    var O=' One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve Thirteen Fourteen Fifteen Sixteen Seventeen Eighteen Nineteen'.split(' '),
        T='  Twenty Thirty Forty Fifty Sixty Seventy Eighty Ninety'.split(' ');
    function w(x){
      if(x<20) return O[x];
      if(x<100) return T[x/10|0]+(x%10?' '+O[x%10]:'');
      if(x<1000) return O[x/100|0]+' Hundred'+(x%100?' '+w(x%100):'');
      if(x<1e6) return w(x/1000|0)+' Thousand'+(x%1000?' '+w(x%1000):'');
      var u=x<1e9?[1e6,' Million']:x<1e12?[1e9,' Billion']:[1e12,' Trillion']; /* no |0 here: it breaks above 2 billion */
      return w(Math.floor(x/u[0]))+u[1]+(x%u[0]?' '+w(x%u[0]):'');
    }
    var c=Math.round(n*100), b=Math.floor(c/100); c%=100;
    return 'ETB '+(w(b)||'Zero')+' & '+(c?w(c):'Zero')+' cents';
  }
  function mask(s){return String(s).replace(/\d{8,}/g,function(d){return d[0]+'****'+d.slice(-4)})}
  /* content per transaction type */
  var HEAD={request:'Loan Request Information',disbursed:'Loan Disbursement Information',repay:'Loan Repayment Information',transfer:'Money Transfer Information',received:'Money Received Information',withdraw:'Withdrawal Information',deposit:'Deposit Information',shares:'Share Purchase Information',fee:'Fee Payment Information',commission:'Commission Payment Information',payment:'Payment Information'};
  function content(t,me){
    var amt=Number(t.amount!=null?t.amount:t.amt)||0, title=String(t.title||''),
        kind=t.type==='loan'||/^Loan Request/i.test(title)?'request':
             /withdr|cash ?out/i.test(title)?'withdraw':
             t.category==='loans'?(t.positive?'disbursed':'repay'):
             /^(Sent|Transfer(red)?) to /i.test(title)?'transfer':
             /^(Received|Transfer(red)?) from /i.test(title)?'received':
             /commission|dividend|interest|bonus/i.test(title)?'commission':
             t.category==='shares'?'shares':t.category==='fee'?'fee':
             t.positive?'deposit':'payment',
        via=mask(t.method||''), internal=!via||/^Vertex/.test(via), ft='FT-'+t.id, rows=[], total='Total amount paid',
        ref=t.ref||ft, acc=String(t.account||'').replace(/^Loan /,''), who=title.replace(/^.*? (to|from) /i,'');
    function add(k,v){if(v) rows.push([k,v])}
    function bank(label){ if(!internal){ add(label,via); add('Bank FT No.',t.ref) } }
    switch(kind){
      case 'request': add('Applicant',me); add('Loan product',title.replace(/^Loan Request: /,'')); add('Status',t.sub||'Pending'); add('Request No.',t.id); total='Requested amount'; break;
      case 'disbursed': add('Lender','Vertex SACCO'); add('Borrower',me); add('Received via',via); add('Loan FT No.',t.ref); total='Total amount received'; break;
      case 'repay': add('Payer',me); bank('Sender bank'); add('Receiver','Vertex SACCO'); add('Loan',acc); total='Total amount repaid'; break;
      case 'transfer': add('Sender',me); add('From account',acc); add('Receiver',who); total='Total amount sent'; break;
      case 'received': add('Sender',who); add('Receiver',me); add('To account',acc); total='Total amount received'; break;
      case 'withdraw': add('Account holder',me); add('From account',acc); add('Paid out via',internal?'Vertex SACCO':via); if(!internal) add('Payout FT No.',t.ref); total='Total amount withdrawn'; break;
      case 'commission': add('Payer','Vertex SACCO'); add('Receiver',me); add('To account',acc); total='Total amount received'; break;
      case 'shares': add('Buyer',me); bank('Sender bank'); add('Receiver','Vertex SACCO'); add('Shares',String(Math.floor(amt/1000)||1)); break;
      case 'deposit': add('Depositor',me); bank('Sender bank'); add('To account',acc); total='Total amount deposited'; break;
      default: add('Payer',me); bank('Sender bank'); add('Receiver','Vertex SACCO'); if(internal) add('From account',acc);
    }
    add('Payment date & time',when(t));
    if(kind!=='request') add('Vertex FT No.',internal&&t.ref?t.ref:ft);
    add('Reason / type of service',{request:'Loan request',disbursed:'Loan disbursement',repay:'Loan repayment',transfer:'Money transfer',received:'Money transfer',withdraw:'Cash withdrawal',shares:'Share capital purchase',deposit:'Savings deposit'}[kind]||title);
    if(kind!=='request'){
      var charge=Number(t.charge)||0, vat=Math.round(charge*15)/100;
      add(kind==='withdraw'?'Withdrawn amount':'Transferred amount',money(amt)); add('Service charge',money(charge)); add('15% VAT on service charge',money(vat));
      add(total,money(amt+(kind==='withdraw'||kind==='transfer'||kind==='payment'?charge+vat:0)));
    } else add(total,money(amt));
    var sum=kind==='withdraw'||kind==='transfer'||kind==='payment'?amt+(Number(t.charge)||0)*1.15:amt;
    return {kind:kind,head:HEAD[kind],amt:sum,rows:rows,ft:kind==='request'?t.id:internal&&t.ref?t.ref:ft};
  }
  window.downloadReceipt = async function(){
    var id=document.getElementById('recId').textContent;
    var reg=window.vxRegReceipt;
    var t=reg?reg.t:appState.dashboard.transactions.find(function(x){return x.id===id}); if(!t) return;
    var mem=appState.member||{}, pass=document.getElementById('passName');
    var me=(reg&&reg.me)||mem.name||mem.fullName||(pass&&pass.textContent.trim())||'Member';
    var no=reg?'Pending':(mem.memberNo||mem.memberId||'VTX0018841');
    var d=content(t,me);
    await Promise.all(['400 15px "RcSG"','700 24px "RcSG"','500 14px "RcET"'].map(function(f){return document.fonts.load(f,'0ቨ')})).catch(function(){});
    var im=await Promise.all([img(A.logo),img(A.seal)]);
    var n=d.rows.length, tt=477+40*Math.max(0,n-2), end=tt+48, W=860, c=document.createElement('canvas');
    var x=c.getContext('2d');
    x.font='400 14px "Helvetica Now Display",Helvetica,"Noto Sans Ethiopic",sans-serif';
    var lines=[''];
    words(d.amt).split(' ').forEach(function(wd){
      var i=lines.length-1, next=lines[i]?lines[i]+' '+wd:wd;
      if(lines[i]&&x.measureText(next).width>493) lines.push(wd); else lines[i]=next;
    });
    var boxH=Math.max(53,lines.length*20+22), ex=boxH-53, H=end+256+ex;
    c.width=W*2; c.height=H*2; x.scale(2,2);
    var art=await img("assets/app/svg-d80963fd.svg");
    var SG='"RcSG",Helvetica,sans-serif', AR='"Helvetica Now Display",Helvetica,"Noto Sans Ethiopic",sans-serif', ET='"RcET",serif', TL='#154f4b';
    function text(s,px,py,size,wt,color,fam,align,max){
      x.fillStyle=color; x.textAlign=align||'left';
      do{x.font=wt+' '+size+'px '+(fam||AR)}while(max&&x.measureText(s).width>max&&--size>9);
      x.fillText(s,px,py);
    }
    function vf(v){return /^(FT-|VTX|TB-|TXN)|\d ETB$/.test(v)?SG:AR}
    function fill(a,b,w,h,col){x.fillStyle=col;x.fillRect(a,b,w,h)}
    function box(a,b,w,h,r,stroke){x.beginPath();x.roundRect(a,b,w,h,r);x.strokeStyle=stroke;x.lineWidth=1.6;x.stroke()}
    fill(0,0,W,H,'#fff'); x.drawImage(art,0,0,860,1181);
    fill(0,0,W,138,TL); fill(0,end+222+ex,W,H-end-222-ex,TL);
    x.drawImage(im[0],74,39,203,203*im[0].height/im[0].width);
    text('Customer Receipt',774,63,36,700,'#fff',SG,'right');
    text('ቨርቴክስ ኃላፊነቱ የተወሰነ መሰረታዊ',763,89,14,500,'#d5e6e0',ET,'right',220);
    text('የቁጠባና ብድር ኅብረት ሥራ ማህበር',763,106,14,500,'#d5e6e0',ET,'right',220);
    function info(h,rs,px){ text(h,px,189,17,700,TL,AR); rs.forEach(function(r,i){var y=219+i*21.7; text(r[0],px,y,13,400,TL); text(String(r[1]),px+119,y,13,400,TL,vf(r[1]),'left',230)}) }
    info('SACCO Information',[['Country:','Ethiopia'],['City:','—'],['Address:','—'],['Tel:','—'],['Email:','—'],['TIN:','—'],['Receipt No:',d.ft]],79);
    info('Member Information',[['Member name:',me],['Member No:',no],['Branch:','—']],446);
    fill(79,386,703,43,TL);
    text(d.head,434,416,24,700,'#fff',SG,'center');
    d.rows.forEach(function(r,i){
      if(i===n-1){ fill(79,tt,703,48,'#f1f1f1'); fill(79,tt,703,1,TL); fill(79,tt+48,703,1,TL);
        text(r[0],122,tt+31,23,700,TL,SG); text(String(r[1]),737,tt+31,23,700,TL,SG,'right',360); return }
      var y=457+i*40; text(r[0],122,y,15,400,TL); text(String(r[1]),737,y,15,400,TL,vf(r[1]),'right',380); fill(79,y+20,703,1,TL);
    });
    text('Amount in words',122,end+54,16,400,TL);
    box(257,end+29,525,boxH,6,TL);
    lines.forEach(function(l,i){text(l,519,end+29+(boxH-lines.length*20)/2+15+i*20,14,400,TL,AR,'center',500)});
    box(121,end+111+ex,661,81,10,'#1f5c36');
    x.font='700 17px '+SG; var a1='Vertex SACCO · ', w1=x.measureText(a1).width; x.font='500 17px '+ET; var a2='አብረን እንደግ!', sx=452-(w1+x.measureText(a2).width)/2;
    text(a1,sx,end+142+ex,17,700,'#1f5c36',SG); text(a2,sx+w1,end+142+ex,17,500,'#1f5c36',ET);
    text('© 2026 Vertex Saving and Credit Cooperative Society Ltd. All rights reserved.',452,end+170+ex,14,400,TL,AR,'center');
    x.save(); x.translate(410,386+(end-386)*.45); x.rotate(-28*Math.PI/180); x.textBaseline='middle';
    text('SAMPLE',0,0,170,700,'rgba(200,50,50,.11)',AR,'center'); x.restore();
    if(d.kind!=='request'){ x.globalAlpha=.85; x.drawImage(im[1],325,490+Math.max(0,n-8)*20,210,210); x.globalAlpha=1; }
    c.toBlob(function(b){
      var a=document.createElement('a'); a.href=URL.createObjectURL(b);
      a.download='Vertex-SACCO-receipt-'+String(t.id).replace(/[^\w-]/g,'')+'.png';
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(function(){URL.revokeObjectURL(a.href)},4000);
      showToast('Receipt downloaded');
    },'image/png');
  };
})();
