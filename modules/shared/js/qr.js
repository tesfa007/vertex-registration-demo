// QR codes for payments at shops: making them (qrcode-generator, MIT) and reading them (jsQR, Apache 2.0). Both files are in modules/shared/vendor and are loaded only when they are needed.
// What stands in a code: VXP:S123456, and when the shop wrote an amount and a bill number VXP:S123456:250.00:Bill 7
(function () {
  'use strict';
  const home = document.currentScript.src.replace(/js\/qr\.js.*$/, 'vendor/'), got = {};
  const load = (file, name) => got[file] || (got[file] = new Promise((ok, no) => { const s = document.createElement('script'); s.src = home + file; s.onload = () => ok(window[name]); s.onerror = () => { delete got[file]; s.remove(); no(new Error('No connection. Check your internet and try again.')); }; document.head.appendChild(s); }));
  window.vxQr = {
    shop: (code, amount, bill) => 'VXP:' + code + (amount ? ':' + Number(amount).toFixed(2) + (bill ? ':' + String(bill).replace(/[^A-Za-z0-9 ./-]/g, '').slice(0, 30) : '') : ''),
    // Returns { code, amount, bill }, or null when this is not a code of a Vertex shop.
    parse: text => { const m = /^VXP:(S\d{6})(?::(\d{1,9}(?:\.\d{1,2})?)(?::([A-Za-z0-9 ./-]{1,30}))?)?$/.exec(String(text || '').trim()); return m && { code: m[1], amount: m[2] ? Number(m[2]) : null, bill: m[3] || '' }; },
    async svg(text) {
      const q = (await load('qrcode-generator.js', 'qrcode'))(0, 'M'); q.addData(text); q.make(); const n = q.getModuleCount(); let p = '';
      for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (q.isDark(y, x)) p += `M${x + 4} ${y + 4}h1v1h-1z`;
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${n + 8} ${n + 8}" shape-rendering="crispEdges" role="img" aria-label="QR code"><path fill="#fff" d="M0 0h${n + 8}v${n + 8}H0z"/><path fill="#111" d="${p}"/></svg>`;
    },
    ready: () => load('jsQR.js', 'jsQR'),
    // Reads a code from a picture, a video or a canvas. Returns the text or null.
    async read(el, most = 900) {
      const jsQR = await load('jsQR.js', 'jsQR'), w = el.videoWidth || el.naturalWidth || el.width, h = el.videoHeight || el.naturalHeight || el.height; if (!w || !h) return null;
      const k = Math.min(1, most / Math.max(w, h)), c = document.createElement('canvas'); c.width = Math.round(w * k); c.height = Math.round(h * k);
      const x = c.getContext('2d', { willReadFrequently: true }); x.drawImage(el, 0, 0, c.width, c.height); return jsQR(x.getImageData(0, 0, c.width, c.height).data, c.width, c.height)?.data || null;
    }
  };
})();
