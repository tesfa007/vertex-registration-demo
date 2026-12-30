// Minimal .xlsx support for simple tables: read the first sheet, or write one sheet of text.
// An .xlsx file is a zip of XML files; the browser can unpack and parse both without a library.
(function () {
  'use strict';
  const MAX = 20 * 1024 * 1024;
  const xml = s => { const d = new DOMParser().parseFromString(s, 'application/xml'); if (d.getElementsByTagName('parsererror').length) throw new Error('The Excel file is damaged'); return d; };
  const tags = (n, t) => [...n.getElementsByTagNameNS('*', t)];

  async function inflate(bytes) {
    const reader = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
    const parts = []; let size = 0;
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > MAX) { reader.cancel(); throw new Error('The Excel file is too large'); }
      parts.push(value);
    }
    return new Blob(parts).text();
  }

  async function unzip(buf) {
    const v = new DataView(buf), u = new Uint8Array(buf);
    let e = buf.byteLength - 22;
    while (e >= 0 && v.getUint32(e, true) !== 0x06054b50) e--;
    if (e < 0) throw new Error('This is not an Excel .xlsx file');
    const files = {};
    let p = v.getUint32(e + 16, true);
    for (let n = v.getUint16(e + 10, true); n > 0; n--) {
      const method = v.getUint16(p + 10, true), size = v.getUint32(p + 20, true), nl = v.getUint16(p + 28, true), local = v.getUint32(p + 42, true);
      const name = new TextDecoder().decode(u.subarray(p + 46, p + 46 + nl));
      const start = local + 30 + v.getUint16(local + 26, true) + v.getUint16(local + 28, true);
      const raw = u.subarray(start, start + size);
      files[name] = () => method === 8 ? inflate(raw) : Promise.resolve(new TextDecoder().decode(raw));
      p += 46 + nl + v.getUint16(p + 30, true) + v.getUint16(p + 32, true);
    }
    return files;
  }

  // Returns [{ row: 2, cells: ['a', 'b'] }]; every value is text.
  async function read(file) {
    const files = await unzip(await file.arrayBuffer());
    const get = async n => { if (!files[n]) throw new Error('This is not an Excel .xlsx file'); return xml(await files[n]()); };
    const book = await get('xl/workbook.xml'), rels = await get('xl/_rels/workbook.xml.rels');
    const sheet = tags(book, 'sheet')[0];
    const rid = sheet && (sheet.getAttributeNS('http://schemas.openxmlformats.org/officeDocument/2006/relationships', 'id') || sheet.getAttribute('r:id'));
    const target = tags(rels, 'Relationship').find(r => r.getAttribute('Id') === rid)?.getAttribute('Target') || '';
    const path = target.startsWith('/') ? target.slice(1) : 'xl/' + target;
    const text = n => tags(n, 't').filter(t => t.parentNode.localName !== 'rPh').map(t => t.textContent).join('');
    const shared = files['xl/sharedStrings.xml'] ? tags(await get('xl/sharedStrings.xml'), 'si').map(text) : [];
    let last = 0;
    return tags(await get(path), 'row').map(r => {
      last = +r.getAttribute('r') || last + 1;
      const cells = []; let c = -1;
      tags(r, 'c').forEach(x => {
        const ref = (x.getAttribute('r') || '').replace(/\d/g, '');
        c = ref ? [...ref].reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0) - 1 : c + 1;
        const t = x.getAttribute('t'), val = tags(x, 'v')[0]?.textContent ?? '';
        if (c < 200) cells[c] = t === 's' ? shared[+val] ?? '' : t === 'inlineStr' ? text(x) : t === 'b' ? (val === '1' ? 'Yes' : 'No') : val;
      });
      return { row: last, cells: Array.from(cells, x => (x ?? '').trim()) };
    }).filter(r => r.cells.some(Boolean));
  }

  const crcTable = Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n >>> 0; });
  const crc = b => { let c = ~0; for (const x of b) c = crcTable[(c ^ x) & 255] ^ (c >>> 8); return ~c >>> 0; };

  function write(rows, sheetName) {
    const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
    const col = n => (n > 25 ? String.fromCharCode(64 + Math.floor(n / 26)) : '') + String.fromCharCode(65 + n % 26);
    const H = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>', M = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main', O = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships', P = 'http://schemas.openxmlformats.org/package/2006/';
    const T = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
    const files = {
      '[Content_Types].xml': `${H}<Types xmlns="${P}content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="${T}sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="${T}worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="${T}styles+xml"/></Types>`,
      '_rels/.rels': `${H}<Relationships xmlns="${P}relationships"><Relationship Id="rId1" Type="${O}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
      'xl/workbook.xml': `${H}<workbook xmlns="${M}" xmlns:r="${O}"><sheets><sheet name="${esc(sheetName)}" sheetId="1" r:id="rId1"/></sheets></workbook>`,
      'xl/_rels/workbook.xml.rels': `${H}<Relationships xmlns="${P}relationships"><Relationship Id="rId1" Type="${O}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${O}/styles" Target="styles.xml"/></Relationships>`,
      // Style 1 is "Text", so Excel keeps the first 0 of phone numbers and codes. Style 2 is a bold heading.
      'xl/styles.xml': `${H}<styleSheet xmlns="${M}"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="3"><xf/><xf numFmtId="49" applyNumberFormat="1"/><xf numFmtId="49" fontId="1" applyNumberFormat="1" applyFont="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`,
      'xl/worksheets/sheet1.xml': `${H}<worksheet xmlns="${M}"><cols><col min="1" max="${rows[0].length}" width="20" style="1" customWidth="1"/></cols><sheetData>${rows.map((r, i) => `<row r="${i + 1}">${r.map((v, j) => `<c r="${col(j)}${i + 1}" s="${i ? 1 : 2}" t="inlineStr"><is><t xml:space="preserve">${esc(v)}</t></is></c>`).join('')}</row>`).join('')}</sheetData></worksheet>`
    };
    const enc = new TextEncoder(), body = [], dir = []; let off = 0, dirSize = 0;
    for (const [name, content] of Object.entries(files)) {
      const n = enc.encode(name), d = enc.encode(content);
      const common = new DataView(new ArrayBuffer(26));
      common.setUint16(0, 20, true); common.setUint16(8, 0x21, true); // version 2.0, 1 Jan 1980
      common.setUint32(10, crc(d), true); common.setUint32(14, d.length, true); common.setUint32(18, d.length, true); common.setUint16(22, n.length, true);
      body.push(new Uint8Array([0x50, 0x4b, 3, 4]), common.buffer, n, d);
      const tail = new DataView(new ArrayBuffer(14)); tail.setUint32(10, off, true);
      dir.push(new Uint8Array([0x50, 0x4b, 1, 2, 20, 0]), common.buffer, tail.buffer.slice(0, 14), n);
      off += 30 + n.length + d.length; dirSize += 46 + n.length;
    }
    const end = new DataView(new ArrayBuffer(22)), count = Object.keys(files).length;
    end.setUint32(0, 0x06054b50, true); end.setUint16(8, count, true); end.setUint16(10, count, true); end.setUint32(12, dirSize, true); end.setUint32(16, off, true);
    return new Blob([...body, ...dir, end.buffer], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
  }
  window.vxXlsx = { read, write };
})();
