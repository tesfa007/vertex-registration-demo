(function () {
  // White mode colours for the savings setup screen
  var stage = document.getElementById('phoneStage'), view = document.getElementById('savingsApplyView'),
      modal = document.getElementById('modalSavingsAccounts');
  if (!stage || !view || !modal) return;
  var TEAL = '#154F4B';
  var rules = [
    ['.sacco-loan-badge-icon', { 'background-color': '#FFFFFF', 'background-image': 'none' }],
    ['.sacco-loan-badge-icon svg', { width: '26px', height: '26px', 'min-width': '26px' }],
    ['#vxQuick .vx-av.new', { 'background-color': TEAL, 'background-image': 'none', border: '1px solid ' + TEAL, color: '#F1F1F1' }],
    ['#vxQuick .vx-av.new svg, #vxQuick .vx-av.new use', { color: '#F1F1F1', fill: '#F1F1F1', stroke: '#F1F1F1' }],
    ['.sacco-btn-apply-loan', { 'background-color': TEAL, 'background-image': 'none', border: '1px solid ' + TEAL, color: '#F1F1F1' }],
    ['.sacco-btn-apply-loan svg, .sacco-btn-apply-loan use', { color: '#F1F1F1', fill: '#F1F1F1', stroke: '#F1F1F1' }],
    ['#modalSavingsAccounts .vxs-amt', { 'background-color': '#F1F1F1', border: '1.5px solid #E2E2E2', 'border-radius': '28px' }],
    ['#modalSavingsAccounts .vxs-amt .vx-step-btn', { 'background-color': TEAL, 'background-image': 'none', border: '1px solid ' + TEAL, color: '#F1F1F1' }],
    ['#modalSavingsAccounts .vxs-amt .vx-step-btn svg', { color: '#F1F1F1', fill: '#F1F1F1' }],
    ['#modalSavingsAccounts .sheet-circle-btn', {
      'background-color': '#F1F1F1',
      'background-image': 'none',
      border: '1px solid #DADADA',
      'box-shadow': 'none'
    }],
    ['#modalSavingsAccounts .vxs-apy', { 'background-color': TEAL, color: '#F1F1F1', '-webkit-text-fill-color': '#F1F1F1' }]
  ];
  var applied = false;
  function paint() {
    var light = stage.classList.contains('vx-light');
    if (!light && !applied) return;
    rules.forEach(function (r) {
      stage.querySelectorAll(r[0]).forEach(function (el) {
        for (var k in r[1]) light ? el.style.setProperty(k, r[1][k], 'important') : el.style.removeProperty(k);
      });
    });
    applied = light;
  }
  new MutationObserver(function () { paint(); setTimeout(paint, 400); }).observe(stage, { attributes: true, attributeFilter: ['class'] });
  new MutationObserver(function () { setTimeout(paint, 50); }).observe(modal, { attributes: true, attributeFilter: ['class'] });
  paint(); setTimeout(paint, 800);
})();
