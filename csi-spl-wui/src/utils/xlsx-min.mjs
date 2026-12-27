/**
 * A minimal, dependency-free .xlsx writer for the mock workspace's hours
 * download (SPL-9561): one sheet, numbers as numbers, text as inline
 * strings, packed as a stored (uncompressed) zip with CRC-32. Only the
 * mock path loads it (a dynamic import); a hub build takes the hub's file.
 */

const CRC_TABLE = (() => {
  const t = new Uint32Array(256)
  for (let n = 0; n < 256; n++) {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    t[n] = c >>> 0
  }
  return t
})()

/** @param {Uint8Array} bytes */
function crc32(bytes) {
  let c = 0xffffffff
  for (const b of bytes) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}

/**
 * Characters XML 1.0 forbids: C0 controls but tab, line feed and carriage
 * return, U+FFFE, U+FFFF and a lone surrogate (UTF-16 code units, no u flag).
 */
const XML_FORBIDDEN = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g

/** Escapes text for XML; a forbidden character becomes U+FFFD, as Go's encoding/xml writes it. @param {string} s */
function esc(s) {
  return s.replace(XML_FORBIDDEN, '\uFFFD').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

/** A1-style column letters for a 0-based index. @param {number} i */
function col(i) {
  let s = ''
  for (let n = i + 1; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(65 + ((n - 1) % 26)) + s
  return s
}

/** @param {Array<Array<string | number>>} rows */
function sheetXml(rows) {
  const body = rows.map((row, r) => {
    const cells = row.map((v, c) => {
      const ref = `${col(c)}${r + 1}`
      if (typeof v === 'number' && Number.isFinite(v)) return `<c r="${ref}"><v>${v}</v></c>`
      return `<c r="${ref}" t="inlineStr"><is><t xml:space="preserve">${esc(String(v ?? ''))}</t></is></c>`
    })
    return `<row r="${r + 1}">${cells.join('')}</row>`
  })
  return `${XML}<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${body.join('')}</sheetData></worksheet>`
}

const XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
const PKG = 'http://schemas.openxmlformats.org/package/2006'

/** The five OOXML parts. @param {string} sheetName @param {Array<Array<string | number>>} rows @returns {Array<[string, string]>} */
function parts(sheetName, rows) {
  return [
    ['[Content_Types].xml', `${XML}<Types xmlns="${PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`],
    ['_rels/.rels', `${XML}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['xl/workbook.xml', `${XML}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="${REL}"><sheets><sheet name="${esc(sheetName)}" sheetId="1" r:id="rId1"/></sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels', `${XML}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/></Relationships>`],
    ['xl/worksheets/sheet1.xml', sheetXml(rows)],
  ]
}

/** @param {number} size @param {Array<[number, number, number]>} fields [offset, bytes 2|4, value] */
function header(size, fields) {
  const v = new DataView(new ArrayBuffer(size))
  for (const [at, n, val] of fields) {
    if (n === 4) v.setUint32(at, val, true)
    else v.setUint16(at, val, true)
  }
  return new Uint8Array(v.buffer)
}

/** A stored (method 0) zip of [name, text] entries, UTF-8 names. @param {Array<[string, string]>} files */
function zipStored(files) {
  const enc = new TextEncoder()
  const local = []
  const central = []
  let offset = 0
  for (const [name, text] of files) {
    const nm = enc.encode(name)
    const data = enc.encode(text)
    const crc = crc32(data)
    local.push(header(30, [[0, 4, 0x04034b50], [4, 2, 20], [6, 2, 0x0800], [14, 4, crc], [18, 4, data.length], [22, 4, data.length], [26, 2, nm.length]]), nm, data)
    central.push(header(46, [[0, 4, 0x02014b50], [4, 2, 20], [6, 2, 20], [8, 2, 0x0800], [16, 4, crc], [20, 4, data.length], [24, 4, data.length], [28, 2, nm.length], [42, 4, offset]]), nm)
    offset += 30 + nm.length + data.length
  }
  const cenSize = central.reduce((n, c) => n + c.length, 0)
  const end = header(22, [[0, 4, 0x06054b50], [8, 2, files.length], [10, 2, files.length], [12, 4, cenSize], [16, 4, offset]])
  const all = [...local, ...central, end]
  const out = new Uint8Array(all.reduce((n, c) => n + c.length, 0))
  let at = 0
  for (const c of all) {
    out.set(c, at)
    at += c.length
  }
  return out
}

/**
 * The bytes of a one-sheet .xlsx; rows[0] is the header row.
 * @param {string} sheetName
 * @param {Array<Array<string | number>>} rows
 */
export function xlsxMinimal(sheetName, rows) {
  return zipStored(parts(sheetName, rows))
}
