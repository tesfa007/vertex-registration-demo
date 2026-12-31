// A button in every password field of the staff portal that shows or hides what was typed. New windows get it by themselves.
(function () {
  'use strict';
  const css = document.createElement('style');
  css.textContent = `.sp-box{position:relative;display:block}.sp-box>input{width:100%;padding-right:44px!important}.sp-eye{all:unset;box-sizing:border-box;position:absolute;right:4px;top:0;bottom:0;margin:auto 0;width:36px;height:36px;display:grid;place-items:center;border-radius:8px;color:#4A6664;cursor:pointer}.sp-eye:hover{color:#154F4B;background:rgba(21,79,75,.07)}.sp-eye:focus-visible{outline:2px solid #154F4B}
    .sp-eye svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:1.9;stroke-linecap:round;stroke-linejoin:round}.sp-eye .x{opacity:0}.sp-eye[aria-pressed=true] .x{opacity:1}.as-form label>.sp-box{margin-top:4px}.as-form label>.sp-box>.pay-input{font-weight:400;border-radius:8px;padding:9px 10px}input::-ms-reveal{display:none}`;
  document.head.appendChild(css);
  function add(i) {
    if (i.closest('.sp-box')) return;
    // The name of the field stays its own label, without the text of the button.
    const l = i.closest('label'), t = l && [...l.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent.trim()).join(' ').trim(); if (t) i.setAttribute('aria-label', t);
    const focus = document.activeElement === i, box = document.createElement('span'), b = document.createElement('button');
    box.className = 'sp-box'; i.before(box); box.append(i, b);
    b.type = 'button'; b.className = 'sp-eye'; b.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/><path class="x" d="M4 4l16 16"/></svg>';
    const set = on => { i.type = on ? 'text' : 'password'; b.setAttribute('aria-pressed', on); b.setAttribute('aria-label', on ? 'Hide password' : 'Show password'); b.title = on ? 'Hide password' : 'Show password'; };
    b.onclick = e => { e.preventDefault(); set(i.type === 'password'); };
    set(false); if (focus) i.focus();
    return set;
  }
  const scan = el => el.querySelectorAll?.('input[type=password]').forEach(add);
  // The sign-in field is hidden again after each try.
  const own = document.getElementById('lpw'), hide = own && add(own);
  // On the document, because the sign-in button stops the click from going further.
  if (hide) document.addEventListener('click', e => { if (e.target.closest?.('#lgo')) hide(false); }, true);
  scan(document.body);
  new MutationObserver(l => l.forEach(m => m.addedNodes.forEach(scan))).observe(document.body, { childList: true });
})();
