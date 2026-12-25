var VX_MAX_PLEDGE = 999999999;
function vxMaxHit() {
  const input = document.getElementById('savingsInitialDeposit');
  const card = input && input.closest('.vxs-amt');
  if (!card) return;
  let note = card.querySelector('.vx-max-note');
  if (!note) {
    note = document.createElement('div');
    note.className = 'vx-max-note';
    note.setAttribute('role', 'status');
    note.style.cssText = 'margin-top:10px;text-align:center;font:700 12px/1.3 "Plus Jakarta Sans",sans-serif;color:#FF6B6B';
    note.style.setProperty('color', '#FF6B6B', 'important');
    note.style.setProperty('-webkit-text-fill-color', '#FF6B6B', 'important');
    card.appendChild(note);
  }
  note.textContent = 'Maximum is ETB ' + VX_MAX_PLEDGE.toLocaleString('en-US');
  clearTimeout(card.vxTimer);
  card.vxTimer = setTimeout(() => note.remove(), 1800);
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  card.animate([0, -10, 9, -7, 5, -3, 0].map(x => ({ transform: 'translateX(' + x + 'px)' })), { duration: 420, easing: 'ease-out' });
  note.animate([{ opacity: 0, transform: 'scale(.8)' }, { opacity: 1, transform: 'scale(1.08)' }, { opacity: 1, transform: 'scale(1)' }], { duration: 300 });
}
(function () {
  // Refuse a keystroke or paste that goes over the maximum; keep what was there before
  let previous = '';
  const isPledge = e => e.target && e.target.id === 'savingsInitialDeposit';
  document.addEventListener('beforeinput', e => { if (isPledge(e)) previous = e.target.value; }, true);
  document.addEventListener('input', e => {
    if (isPledge(e) && Number(e.target.value) > VX_MAX_PLEDGE) { e.target.value = previous; vxMaxHit(); }
  }, true);
})();
function vxFitSavings() {
  const set = (el, k, v) => el.style.setProperty(k, v, 'important');
  const input = document.getElementById('savingsInitialDeposit');
  if (input && input.parentElement.clientWidth) {
    const box = input.parentElement, tag = box.querySelector('small');
    const room = box.clientWidth - (tag ? tag.offsetWidth : 0) - 10;
    const ctx = document.createElement('canvas').getContext('2d');
    let size = 38, width;
    do {
      const cs = getComputedStyle(input);
      ctx.font = cs.fontWeight + ' ' + size + 'px ' + cs.fontFamily;
      width = Math.ceil(ctx.measureText(input.value || '0').width) + 6;
    } while (width > room && --size > 16);
    set(input, 'font-size', size + 'px');
    set(input, 'width', Math.min(width, room) + 'px');
    set(input, 'min-width', '0');
  }
  const shrink = (el, box, min) => {
    if (!el || !box || !box.clientWidth) return;
    el.style.removeProperty('font-size');
    let size = parseFloat(getComputedStyle(el).fontSize);
    while (box.scrollWidth > box.clientWidth && size > min) set(el, 'font-size', --size + 'px');
  };
  const big = document.getElementById('proj5Yr');
  if (big) shrink(big, big.parentElement, 18);
  ['proj1Yr', 'proj3Yr', 'projEarn1Yr', 'projEarn3Yr'].forEach(id => {
    const el = document.getElementById(id);
    if (el) shrink(el, el.parentElement, 9);
  });
}
(function () {
  const box = document.getElementById('savingsInitialDeposit');
  if (box && window.ResizeObserver) new ResizeObserver(vxFitSavings).observe(box.parentElement);
  if (document.fonts) document.fonts.ready.then(vxFitSavings);
})();
