(function(){
/* Shader: verbatim from tebta_cinematic.html */
const F=`precision highp float;uniform vec2 R;uniform float T,H,K,E,J,S;uniform sampler2D M;uniform vec2 B;
float cap(vec2 p,float h,float r){p.y-=clamp(p.y,-h,h);return length(p)-r;}
mat2 rot(float a){return mat2(cos(a),-sin(a),sin(a),cos(a));}
void main(){
 vec2 p=(gl_FragCoord.xy/R*2.-1.)*1.45;
 vec2 q=p-vec2(0.,J-.1*E);q/=vec2(1.+S,1.-S);
 float a=atan(q.y,q.x),d=length(q),px=3./R.x;
 float w=.042*sin(2.*a-T*1.7)+.03*sin(3.*a+T*2.3+sin(T*.9))+.016*sin(4.*a-T*2.9)+.007*sin(7.*a+T*3.7);
 w+=B.x*cos(2.*a)+B.y*sin(2.*a)-.06*E*max(sin(a),0.);
 vec2 n=q/(1.+w*smoothstep(.1,1.,d));
 float rim=smoothstep(.55,.92,d);
 n=rot(rim*(.22*sin(T*.8+a*2.)+.12*sin(T*1.6-a*3.)))*n;
 vec2 f=vec2(sin(n.y*3.5+T*1.9)+.5*sin(n.x*6.-T*2.4),cos(n.x*3.5-T*1.6)+.5*cos(n.y*6.+T*2.1));
 n+=.03*f*(1.-smoothstep(.55,.97,d))*smoothstep(.05,.5,d);
 float sa=K*.9*exp(-3.*dot(n,n))*sin(T*1.7);
 vec2 uv=rot(sa)*n/2.5972+.5;uv.y=1.-uv.y;
 vec4 t=texture2D(M,clamp(uv,0.,1.));
 n=q/(1.+w*.5);
 vec3 col=t.rgb;
 float sw=sin(atan(n.y,n.x)*2.+length(n)*10.-T*3.);
 col+=vec3(.1,.45,.25)*K*smoothstep(.3,1.,sw)*(1.-smoothstep(.2,.8,d));
 float lum=dot(col,vec3(.3,.6,.1));
 col=mix(col,lum*vec3(1.9,1.15,.45),E*smoothstep(.6,.95,d));
 col*=1.-.25*E;
 float blink=1.-.92*exp(-pow((mod(T,3.8)-3.5)/.07,2.))*(1.-H);
 float eye=1.;
 for(int i=0;i<2;i++){
  float sx=float(i)*2.-1.;
  vec2 e=n-vec2((i==0?-0.1853:0.1730)+.05*K*sin(T*1.6),0.2266+.13*K-.08*E);
  e=rot(sx*.38*E)*e;
  float pill=cap(vec2(e.x,e.y/blink),.043,.049)*min(blink+.15,1.);
  vec2 h=e+vec2(0.,.03);
  float arc=h.y>0.?abs(length(h)-.085)-.022:length(vec2(abs(h.x)-.085,h.y))-.022;
  eye=min(eye,mix(pill,arc,H));
 }
 col=mix(col,vec3(.97,1.,.99),1.-smoothstep(-px,px,eye));
 col+=vec3(.45,1.,.7)*exp(-28.*max(eye,0.))*.14*step(0.,eye);
 vec3 o=col*t.a;float oa=t.a;
 if(J>.04)for(int i=0;i<6;i++){
  float k=float(i)*1.047+.4;vec2 c=vec2(cos(k),sin(k))*(1.02+J*.8);
  float s=.045+.025*mod(float(i),3.)*.5;vec2 l=(p-c)/s;float dd=length(l);
  float m=(1.-smoothstep(.85,1.,dd))*smoothstep(.04,.14,J)*(1.-oa);
  vec3 dc=mix(vec3(.05,.35,.3),vec3(.75,1.,.95),smoothstep(.45,1.,dd))+exp(-12.*dot(l-vec2(-.35,.4),l-vec2(-.35,.4)));
  o+=dc*m;oa+=m;
 }
 gl_FragColor=vec4(min(o,vec3(oa)),oa);
}`;

const NAMES={idle:'Idle',happy:'Happy',thinking:'Thinking',success:'Success',error:'Error'};
const calm=window.matchMedia('(prefers-reduced-motion: reduce)');
let c=null,engine=null,dead=false,current='idle',size=160,calmTimer=0,io=null,mo=null,onScreen=true;

function createEngine(c){
  const gl=c.getContext('webgl');
  if(!gl)return null;
  const P=gl.createProgram();
  [[gl.VERTEX_SHADER,'attribute vec2 v;void main(){gl_Position=vec4(v,0.,1.);}'],[gl.FRAGMENT_SHADER,F]].forEach(([t,s])=>{const h=gl.createShader(t);gl.shaderSource(h,s);gl.compileShader(h);if(!gl.getShaderParameter(h,gl.COMPILE_STATUS))console.error(gl.getShaderInfoLog(h));gl.attachShader(P,h)});
gl.linkProgram(P);gl.useProgram(P);
gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());gl.bufferData(gl.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),gl.STATIC_DRAW);gl.enableVertexAttribArray(0);gl.vertexAttribPointer(0,2,gl.FLOAT,false,0,0);
const u={};for(const k of 'R T H K E J S B'.split(' '))u[k]=gl.getUniformLocation(P,k);
  if(!gl.getProgramParameter(P,gl.LINK_STATUS))return null;

  let ready=false,running=false,raf=0,pausedAt=performance.now()/1000,lastX=0,lastY=0;
  /* Stands in for window.requestAnimationFrame so the original loop can be paused without editing it. */
  const requestAnimationFrame=fn=>{
    if(!ready){ready=true;sync();return}
    if(running)raf=window.requestAnimationFrame(fn);
  };
  const img=new Image();img.onload=()=>{gl.bindTexture(gl.TEXTURE_2D,gl.createTexture());gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,img);for(const [p,v] of [[gl.TEXTURE_MIN_FILTER,gl.LINEAR],[gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE],[gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE]])gl.texParameteri(gl.TEXTURE_2D,p,v);requestAnimationFrame(frame)};img.src='assets/app/webp-4bf38de9.webp';
  let bx=0,by=0,vx=0,vy=0,last=0,nextDrop=0;
function poke(x,y){vx+=x;vy+=y}
  c.onpointerdown=c.onpointerenter=e=>{lastX=e.clientX;lastY=e.clientY};
  c.onpointermove=e=>{
    const dx=e.movementX||e.clientX-lastX||0,dy=e.movementY||e.clientY-lastY||0; /* some touch browsers give no movementX */
    lastX=e.clientX;lastY=e.clientY;
    if(!calm.matches)poke(dx*.004,dy*.004);
  };
  let state='Idle',since=0,now=0,H=0,K=0,E=0;
  function set(s){state=s;since=now}
  c.onclick=()=>{if(!calm.matches)poke(1.4,.6);setState('success')};
  function frame(ms){
 now=ms/1000;const t=now-since,ok=state==='Success';
 H+=((state==='Happy'||ok?1:0)-H)*.15;K+=((state==='Thinking'?1:0)-K)*.08;E+=((state==='Error'?1:0)-E)*.08;
 let J=Math.sin(now*1.6)*.025,S=Math.sin(now*1.6)*.008;
 if(ok&&t<1.5){const x=Math.min(t/1.1,1);J+=Math.abs(Math.sin(x*Math.PI*2))*(1-x)*.4;S+=.1*Math.sin(t*14)*Math.exp(-t*3)}
 if(ok&&t>2)set('Idle');
 const dt=Math.min(now-last,.033);last=now;
 if(now>nextDrop){poke((Math.random()-.5)*.35,(Math.random()-.5)*.35);nextDrop=now+1.6}
 vx+=(-90*bx-4*vx)*dt;vy+=(-90*by-4*vy)*dt;bx+=vx*dt;by+=vy*dt;
 gl.uniform2f(u.B,Math.max(-.12,Math.min(.12,bx)),Math.max(-.12,Math.min(.12,by)));
 gl.viewport(0,0,c.width,c.height);gl.uniform2f(u.R,c.width,c.height);
 for(const [k,v] of [['T',now],['H',H],['K',K],['E',E],['J',J],['S',S]])gl.uniform1f(u[k],v);
 gl.drawArrays(gl.TRIANGLES,0,3);requestAnimationFrame(frame);
}

  /* Reduced motion: one static pose per state, no loop, no wobble. */
  function still(){
    H=state==='Happy'||state==='Success'?1:0;K=state==='Thinking'?1:0;E=state==='Error'?1:0;
    gl.viewport(0,0,c.width,c.height);gl.uniform2f(u.R,c.width,c.height);gl.uniform2f(u.B,0,0);
    for(const [k,v] of [['T',0],['H',H],['K',K],['E',E],['J',0],['S',0]])gl.uniform1f(u[k],v);
    gl.drawArrays(gl.TRIANGLES,0,3);
  }
  return {
    set(name){
      const t=performance.now()/1000;
      if(!running){if(pausedAt){nextDrop+=t-pausedAt}pausedAt=t}
      now=t;set(name);
    },
    run(want){
      const t=performance.now()/1000;
      if(want&&!running){
        const gap=pausedAt?t-pausedAt:0;since+=gap;nextDrop+=gap;
        now=last=t;pausedAt=0;running=true;raf=window.requestAnimationFrame(frame);
      }else if(!want&&running){
        running=false;pausedAt=t;window.cancelAnimationFrame(raf);
      }
    },
    still(){if(ready)still()},
    get ready(){return ready},
    get running(){return running}
  };
}

function visible(){
  if(!c||!c.isConnected)return false;
  const m=c.closest('#modalAiAssistant');if(m&&!m.classList.contains('active'))return false; /* chat closed */
  for(const d of document.querySelectorAll('.sacco-drawer-backdrop.active'))if(!d.contains(c))return false; /* another sheet is covering him */
  if(c.checkVisibility)return c.checkVisibility({opacityProperty:true,visibilityProperty:true,checkOpacity:true,checkVisibilityCSS:true});
  for(let e=c;e;e=e.parentElement){const s=getComputedStyle(e);if(s.display==='none'||s.visibility==='hidden'||s.opacity==='0')return false}
  return true;
}
function sync(){
  if(!engine)return;
  const show=!document.hidden&&onScreen&&visible();
  if(calm.matches){engine.run(false);if(show)engine.still()}
  else engine.run(show&&engine.ready);
}
function resize(){
  if(!c)return;
  const px=Math.round(size*Math.min(window.devicePixelRatio||1,2));
  if(c.width!==px){c.width=c.height=px}
  c.style.width=c.style.height=size+'px';
  sync();
}
function init(){
  if(engine)return true;
  if(dead)return false;
  c=document.createElement('canvas');
  c.className='tebta-canvas';c.setAttribute('role','img');c.setAttribute('aria-label','Tebta mascot');
  try{engine=createEngine(c)}catch(err){engine=null;console.warn('Tebta unavailable:',err)}
  if(!engine){dead=true;c=null;return false}
  c.addEventListener('webglcontextlost',e=>{e.preventDefault();if(engine)engine.run(false);engine=null;c.style.visibility='hidden';c.dispatchEvent(new CustomEvent('tebta:lost',{bubbles:true}))});
  c.addEventListener('webglcontextrestored',()=>{engine=createEngine(c);if(engine){c.style.visibility='';engine.set(NAMES[current]);document.dispatchEvent(new Event('tebta:restored'));sync()}});
  io=window.IntersectionObserver&&new IntersectionObserver(es=>{onScreen=es[es.length-1].isIntersecting;sync()});
  if(io)io.observe(c);
  mo=new MutationObserver(()=>{sync();setTimeout(sync,450)});
  engine.set(NAMES[current]);
  return true;
}
function setState(name){
  if(!NAMES[name])return false;
  current=name;
  if(!init())return false;
  clearTimeout(calmTimer);
  engine.set(NAMES[name]);
  if(calm.matches&&name==='success')calmTimer=setTimeout(()=>setState('idle'),2000);
  sync();
  return true;
}
/* Move the single canvas into `parent`. Returns false if WebGL is unavailable. */
function mount(parent,px){
  if(!parent||!init())return false;
  size=px||160;onScreen=true;
  parent.appendChild(c);
  mo.disconnect();
  for(let e=parent;e;e=e.parentElement)mo.observe(e,{attributes:true,attributeFilter:['class','style','hidden','open']});
  resize();
  return true;
}
function unmount(){
  if(!c)return;
  mo.disconnect();clearTimeout(calmTimer);
  c.remove();
  if(engine)engine.run(false);
}
document.addEventListener('visibilitychange',sync);
document.addEventListener('transitionend',sync,true);
document.addEventListener('animationend',sync,true);
window.addEventListener('resize',resize);
if(calm.addEventListener)calm.addEventListener('change',sync);

window.Tebta=Object.freeze({setState,mount,unmount,get animating(){return !!engine&&engine.running}});

/* ---- Placement: the chat sheet only (the header icon is a static SVG) ---- */
const button=document.getElementById('saccoFloatingAiBtn'),chat=document.getElementById('modalAiAssistant');
const avatar=chat&&chat.querySelector('.ai-bot-avatar-container');
if(!button||!avatar)return;
const sheet=chat&&chat.querySelector('.sacco-ai-drawer-sheet'),badge=chat&&chat.querySelector('.ai-header-aura-badge');
const BARE=['background','border-color','box-shadow'];
function undress(){
  if(avatar)avatar.classList.remove('tebta-chat');
  if(badge){badge.classList.remove('tebta-head');[...BARE,'overflow','position'].forEach(p=>badge.style.removeProperty(p))}
}
function place(){
  if(!chat.classList.contains('active')){sync();return} /* closed: stays where it is, paused */
  /* During a conversation the app hides the greeting, so he moves up beside "Vertex AI". */
  const top=!!badge&&sheet.classList.contains('vx-chatting');
  const target=top?badge:avatar;
  if(c&&c.parentNode===target&&engine){sync();return}
  undress();
  if(!mount(target,top?64:120))return; /* no WebGL: the original icons stay */
  if(target===avatar){avatar.classList.add('tebta-chat');return}
  target.classList.add('tebta-head');
  BARE.forEach(p=>target.style.setProperty(p,p==='box-shadow'?'none':'transparent','important'));
  if(top){badge.style.setProperty('overflow','visible','important');badge.style.setProperty('position','relative','important')}
}
if(chat){const watch=new MutationObserver(place);[chat,sheet].forEach(el=>el&&watch.observe(el,{attributes:true,attributeFilter:['class']}))}
/* Re-check visibility when any other sheet opens or closes. */
new MutationObserver(list=>{if(list.some(m=>m.target.classList.contains('sacco-drawer-backdrop'))){sync();setTimeout(sync,450)}})
  .observe(document.body,{subtree:true,attributes:true,attributeFilter:['class']});
document.addEventListener('tebta:lost',undress);
document.addEventListener('tebta:restored',()=>{if(c)c.remove();place()});
init(); /* create the single WebGL context up front; it stays paused until the chat opens */
place();
})();
