(function(){
  var PROPS=/^(background|background-color|background-image|background-position.*|background-size|background-repeat.*|color|fill|stroke|stop-color|-webkit-text-fill-color|border.*color|border|border-(top|right|bottom|left)|box-shadow|text-shadow|outline.*|--(?!vx-|vxr-icon|on$|on-mint$)[\w-]+)$/;
  var COLOR=/#[0-9a-fA-F]{3,8}\b|rgba?\([^()]*\)|\bwhite\b(?!-)|\bblack\b(?!-)/g;
  function parse(c){
    if(c==='white')c='#fff'; if(c==='black')c='#000';
    if(c[0]==='#'){var h=c.slice(1); if(h.length<5)h=h.replace(/./g,'$&$&');
      return [0,2,4].map(function(i){return parseInt(h.substr(i,2),16)}).concat(h.length===8?parseInt(h.substr(6),16)/255:1);}
    var n=c.match(/[\d.]+/g); if(!n||n.length<3)return null;
    return [+n[0],+n[1],+n[2],n.length>3?+n[3]:1];
  }
  function rgba(r,a){return 'rgba('+r+','+Math.round(a*100)/100+')'}
  var TEAL='21,79,75',INK='12,52,51',SILVER='241,241,241',WHITE='255,255,255',PALE='241,241,241',MINT='83,254,122',EMER='21,79,75',SUB='74,102,100';
  function map(c,role){
    var p=parse(c); if(!p)return c; var a=p[3]; if(a===0)return c;
    var mx=Math.max(p[0],p[1],p[2])/255,mn=Math.min(p[0],p[1],p[2])/255,L=(mx+mn)/2,S=mx===mn?0:(mx-mn)/(1-Math.abs(2*L-1));
    var warm=S>.45&&p[0]>p[1]; if(warm)return c;            /* keep alerts, gold, red */
    var green=S>.4&&L>.3&&L<.85;
    if(role==='text'){
      if(green||(L>=.2&&L<.45&&S>.15))return rgba(TEAL,Math.max(a,.85));
      if(L>.75)return rgba(INK,Math.max(a,.65));
      if(L>.4)return rgba(SUB,Math.max(a,.85));
      return rgba(INK,a);
    }
    if(role==='border'){ if(green)return rgba(EMER,a); return rgba(TEAL,Math.min(a,.16)); }
    if(role==='shadow'){ if(green)return rgba(EMER,a*.6); return rgba(TEAL,Math.min(a*.3,.18)); }
    /* backgrounds */
    if(green)return rgba(L>.6?MINT:EMER,a);
    if(L>.8)return a<.5?rgba(TEAL,a*.6):c;
    if(L<.05)return rgba(SILVER,a);
    if(L<.19)return rgba(WHITE,a>.6?Math.max(a,.96):a);
    if(L<.45)return rgba(S>.12?PALE:WHITE,a);
    return c;
  }
  function role(prop){ return /shadow|glow/.test(prop)?'shadow':/^(color|fill|stroke|-webkit-text-fill-color|--(pri|ink|ink-sub|ink-muted|text|muted|t|m|tx|dim|mf|mm|vs-ink|vs-sub|vs-acc|vxr-fg|vxi-ink|vxb-link|vxb-muted|vxb-fg|vxb-chip-fg|vxb-dis-fg|a|ac|up|g|acc|mint))$/.test(prop)?'text':/border|outline|--(l|line|line-soft|mgb|vs-line|vs-ring|vxb-ring|card-border)$/.test(prop)?'border':'bg'; }
  function convert(prop,val){
    if(prop==='text-shadow')return 'none';
    var r=role(prop);
    val=val.replace(/var\(--vx-bg\)/g,'linear-gradient(180deg,#F1F1F1,#FFFFFF)');
    return val.replace(/url\([^)]*\)|#[0-9a-fA-F]{3,8}\b|rgba?\([^()]*\)|\bwhite\b(?!-)|\bblack\b(?!-)/g,function(m){return m.indexOf('url(')===0?m:map(m,r)});
  }
  function decls(css){
    var out=[];
    css.split(/;(?![^()]*\))/).forEach(function(d){
      var i=d.indexOf(':'); if(i<0)return;
      var k=d.slice(0,i).trim(),v=d.slice(i+1).trim(),imp=/\s*!important$/.test(v);
      v=v.replace(/\s*!important$/,'');
      if(v&&PROPS.test(k))out.push(k+':'+convert(k,v)+(imp?'!important':''));
    });
    return out.join(';');
  }
  function split(sel){var o=[],d=0,s='';for(var ch of sel){if(ch==='(')d++;if(ch===')')d--;if(ch===','&&!d){o.push(s);s=''}else s+=ch}o.push(s);return o}
  function walk(rules){
    var css='';
    for(var r of rules){
      if(r.selectorText){
        if(r.selectorText.indexOf('data-theme="light"')>-1||r.selectorText.indexOf('vx-light')>-1)continue;
        var body=decls(r.style.cssText); if(!body)continue;
        css+=split(r.selectorText).map(function(s){
          var i=s.indexOf('::'),w=':where(.vx-light,.vx-light *)';
          return i<0?s+w:s.slice(0,i)+(/[\s>+~]$/.test(s.slice(0,i))||!i?'*':'')+w+s.slice(i);
        }).join(',')+'{'+body+'}\n';
      } else if(r.media&&r.cssRules){ css+='@media '+r.media.mediaText+'{'+walk(r.cssRules)+'}\n'; }
    }
    return css;
  }
  var sheet,stage,orig=new Map(),ATTR=['style','fill','stroke','stop-color'];
  /* also re-colors styles that scripts write later */
  function inline(on){
    if(!on){orig.forEach(function(o,el){for(var k in o)if(el.getAttribute(k)===o[k][1])el.setAttribute(k,o[k][0])});orig.clear();return}
    stage.querySelectorAll('[style],[fill],[stroke],[stop-color]').forEach(function(el){
      if(el.closest('.sacco-ad-carousel-wrap'))return;
      var o=orig.get(el)||{};
      ATTR.forEach(function(k){
        var v=el.getAttribute(k); if(!v||(o[k]&&o[k][1]===v)||!v.match(COLOR))return;
        var n=k==='style'?v.split(/;(?![^;()]*(?:\([^()]*\)[^;()]*)*\))/).map(function(d){
          var i=d.indexOf(':'),p=d.slice(0,i).trim();
          return i>0&&PROPS.test(p)?p+':'+convert(p,d.slice(i+1)):d;
        }).join(';'):convert(k,v);
        if(k==='style'&&el.classList.contains('sacco-hero-card'))n+=';background:linear-gradient(150deg,#fff,rgba(255,255,255,.82))!important';
        if(n!==v){o[k]=[v,n];orig.set(el,o);el.setAttribute(k,n)}
      });
    });
  }
  window.vxLight=function(on){
    stage=document.getElementById('phoneStage');
    if(on&&!sheet){
      var css='';
      for(var s of document.styleSheets){ if(/^(vxd-dividend|vxd-transfer|vx-light-base|vx-pure-white|vx-light-perf|vx-ad-perf|vx-white-headers|vx-light-depth|vx-passbook-activation|vx-light-surfaces|vx-light-brand-match|vx-light-ai-and-tiles|vx-light-polish-final|vx-light-teal-all|vx-dark-compat)$/.test(s.ownerNode.id))continue; try{css+=walk(s.cssRules)}catch(e){} }
      var base=document.getElementById('vx-light-base');
      sheet=document.createElement('style'); sheet.id='vx-light-gen'; sheet.textContent=css;
      document.body.append(sheet,base);var w=document.getElementById('vx-white-6030');w&&document.body.append(w);['vx-white-headers','vx-light-depth','vx-passbook-activation','vx-light-surfaces','vx-light-brand-match','vx-light-ai-and-tiles','vx-light-polish-final','vx-light-teal-all','vx-dark-compat','vx-ad-perf','vx-light-perf'].forEach(function(id){var x=document.getElementById(id);x&&document.body.append(x)});
      window.vxInline=function(){if(stage&&stage.classList.contains('vx-light'))inline(true)};
    }
    if(sheet)sheet.disabled=!on;
    stage.classList.toggle('vx-light',on);
    stage.classList.toggle('vx2',on);
  };
  /* removed redundant double stylesheet rebuild */
})();
