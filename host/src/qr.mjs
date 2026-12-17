// Zero-dependency ISO/IEC 18004 QR Code encoder (Byte mode, ECC Level L, Versions 1..25).
// Supports payloads up to 1,273 UTF-8 bytes and renders to terminal Unicode half-blocks or SVG.

// [totalCodewords, ecPerBlock, group1Blocks, group1Data, group2Blocks, group2Data] for ECC Level L (Versions 1..25)
const VERSION_TABLE_L = [
  null,
  [26, 7, 1, 19, 0, 0],
  [44, 10, 1, 34, 0, 0],
  [70, 15, 1, 55, 0, 0],
  [100, 20, 1, 80, 0, 0],
  [134, 26, 1, 108, 0, 0],
  [172, 18, 2, 68, 0, 0],
  [196, 20, 2, 78, 0, 0],
  [242, 24, 2, 97, 0, 0],
  [292, 30, 2, 116, 0, 0],
  [346, 18, 2, 68, 2, 69],
  [404, 20, 4, 81, 0, 0],
  [466, 24, 2, 92, 2, 93],
  [532, 26, 4, 107, 0, 0],
  [581, 30, 3, 115, 1, 116],
  [655, 22, 5, 87, 1, 88],
  [733, 24, 5, 98, 1, 99],
  [815, 28, 1, 107, 5, 108],
  [901, 30, 5, 120, 1, 121],
  [991, 28, 3, 113, 4, 114],
  [1085, 28, 3, 107, 5, 108],
  [1156, 28, 4, 116, 4, 117],
  [1258, 28, 2, 111, 7, 112],
  [1364, 30, 4, 121, 5, 122],
  [1474, 30, 6, 117, 4, 118],
  [1588, 26, 8, 106, 4, 107],
];

const ALIGNMENT_PATTERNS = [
  [],
  [],
  [6, 18],
  [6, 22],
  [6, 26],
  [6, 30],
  [6, 34],
  [6, 22, 38],
  [6, 24, 42],
  [6, 26, 46],
  [6, 28, 50],
  [6, 30, 54],
  [6, 32, 58],
  [6, 34, 62],
  [6, 26, 46, 66],
  [6, 26, 48, 70],
  [6, 26, 50, 74],
  [6, 30, 54, 78],
  [6, 30, 56, 82],
  [6, 30, 58, 86],
  [6, 34, 62, 90],
  [6, 28, 50, 72, 94],
  [6, 26, 50, 74, 98],
  [6, 30, 54, 78, 102],
  [6, 28, 54, 80, 106],
  [6, 32, 58, 84, 110],
];

// GF(256) with primitive polynomial 0x11d
const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
{
  let x = 1;
  for (let i = 0; i < 255; i++) {
    GF_EXP[i] = x;
    GF_LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i++) {
    GF_EXP[i] = GF_EXP[i - 255];
  }
}

function gfMul(a, b) {
  if (a === 0 || b === 0) return 0;
  return GF_EXP[GF_LOG[a] + GF_LOG[b]];
}

function rsGeneratorPoly(degree) {
  let poly = new Uint8Array([1]);
  for (let i = 0; i < degree; i++) {
    const next = new Uint8Array(poly.length + 1);
    const factor = GF_EXP[i];
    for (let j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], factor);
    }
    poly = next;
  }
  return poly;
}

function rsRemainder(data, ecCount) {
  const gen = rsGeneratorPoly(ecCount);
  const rem = new Uint8Array(ecCount);
  for (let i = 0; i < data.length; i++) {
    const factor = data[i] ^ rem[0];
    rem.copyWithin(0, 1);
    rem[ecCount - 1] = 0;
    if (factor !== 0) {
      for (let j = 0; j < ecCount; j++) {
        rem[j] ^= gfMul(gen[j + 1], factor);
      }
    }
  }
  return rem;
}

function selectVersion(byteLength) {
  for (let v = 1; v < VERSION_TABLE_L.length; v++) {
    const [, , g1, d1, g2, d2] = VERSION_TABLE_L[v];
    const dataCapacityBytes = g1 * d1 + g2 * d2;
    const countBits = v <= 9 ? 8 : 16;
    const overheadBits = 4 + countBits;
    const maxBytes = Math.floor((dataCapacityBytes * 8 - overheadBits) / 8);
    if (byteLength <= maxBytes) return v;
  }
  throw new Error(`Payload too large for QR code (${byteLength} bytes)`);
}

function buildCodewords(bytes, version) {
  const [, ecPerBlock, g1, d1, g2, d2] = VERSION_TABLE_L[version];
  const dataCapacity = g1 * d1 + g2 * d2;
  const bits = [];
  const pushBits = (val, len) => {
    for (let i = len - 1; i >= 0; i--) {
      bits.push((val >>> i) & 1);
    }
  };

  // Mode indicator: Byte (0100)
  pushBits(0b0100, 4);
  pushBits(bytes.length, version <= 9 ? 8 : 16);
  for (const b of bytes) pushBits(b, 8);

  const totalDataBits = dataCapacity * 8;
  const termBits = Math.min(4, totalDataBits - bits.length);
  pushBits(0, termBits);
  while (bits.length % 8 !== 0) bits.push(0);

  const dataBytes = [];
  for (let i = 0; i < bits.length; i += 8) {
    let v = 0;
    for (let j = 0; j < 8; j++) v = (v << 1) | bits[i + j];
    dataBytes.push(v);
  }

  let padToggle = 0;
  while (dataBytes.length < dataCapacity) {
    dataBytes.push(padToggle === 0 ? 0xec : 0x11);
    padToggle ^= 1;
  }

  // Split into blocks & compute RS ECC
  const dataBlocks = [];
  const ecBlocks = [];
  let offset = 0;
  for (let i = 0; i < g1; i++) {
    const block = Uint8Array.from(dataBytes.slice(offset, offset + d1));
    offset += d1;
    dataBlocks.push(block);
    ecBlocks.push(rsRemainder(block, ecPerBlock));
  }
  for (let i = 0; i < g2; i++) {
    const block = Uint8Array.from(dataBytes.slice(offset, offset + d2));
    offset += d2;
    dataBlocks.push(block);
    ecBlocks.push(rsRemainder(block, ecPerBlock));
  }

  // Interleave
  const out = [];
  const maxDataLen = Math.max(d1, d2);
  for (let i = 0; i < maxDataLen; i++) {
    for (const block of dataBlocks) {
      if (i < block.length) out.push(block[i]);
    }
  }
  for (let i = 0; i < ecPerBlock; i++) {
    for (const block of ecBlocks) {
      out.push(block[i]);
    }
  }
  return out;
}

function drawFinder(modules, isFunction, row, col, size) {
  for (let dy = -1; dy <= 7; dy++) {
    for (let dx = -1; dx <= 7; dx++) {
      const r = row + dy;
      const c = col + dx;
      if (r < 0 || r >= size || c < 0 || c >= size) continue;
      const dist = Math.max(Math.abs(dy - 3), Math.abs(dx - 3));
      const dark = dist !== 2 && dist !== 4;
      modules[r][c] = dark ? 1 : 0;
      isFunction[r][c] = 1;
    }
  }
}

function drawAlignment(modules, isFunction, centerR, centerC) {
  for (let dy = -2; dy <= 2; dy++) {
    for (let dx = -2; dx <= 2; dx++) {
      const dist = Math.max(Math.abs(dy), Math.abs(dx));
      modules[centerR + dy][centerC + dx] = dist !== 1 ? 1 : 0;
      isFunction[centerR + dy][centerC + dx] = 1;
    }
  }
}

function formatBitsForMask(mask) {
  // ECC Level L = 01
  const data = (0b01 << 3) | mask;
  let rem = data << 10;
  for (let i = 14; i >= 10; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x537 << (i - 10);
    }
  }
  return ((data << 10) | rem) ^ 0x5412;
}

function versionBits(version) {
  let rem = version << 12;
  for (let i = 17; i >= 12; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x1f25 << (i - 12);
    }
  }
  return (version << 12) | rem;
}

function drawFormatBits(modules, isFunction, size, mask) {
  const bits = formatBitsForMask(mask);
  // Copy 1: around top-left finder (bit 14 at (8,0) down to bit 0 at (0,8))
  const tlCoords = [
    [8, 0], [8, 1], [8, 2], [8, 3], [8, 4], [8, 5], [8, 7], [8, 8],
    [7, 8], [5, 8], [4, 8], [3, 8], [2, 8], [1, 8], [0, 8],
  ];
  for (let i = 0; i < 15; i++) {
    const bit = (bits >>> (14 - i)) & 1;
    const [r, c] = tlCoords[i];
    modules[r][c] = bit;
    isFunction[r][c] = 1;
  }

  // Copy 2: bottom-left vertical (bits 14..8) and top-right horizontal (bits 7..0)
  for (let i = 0; i < 7; i++) {
    const bit = (bits >>> (14 - i)) & 1;
    modules[size - 1 - i][8] = bit;
    isFunction[size - 1 - i][8] = 1;
  }
  modules[size - 8][8] = 1;
  isFunction[size - 8][8] = 1;
  for (let i = 0; i < 8; i++) {
    const bit = (bits >>> (7 - i)) & 1;
    modules[8][size - 8 + i] = bit;
    isFunction[8][size - 8 + i] = 1;
  }
}

function drawVersionBits(modules, isFunction, size, version) {
  if (version < 7) return;
  const bits = versionBits(version);
  for (let i = 0; i < 18; i++) {
    const bit = (bits >>> i) & 1;
    const a = size - 11 + (i % 3);
    const b = Math.floor(i / 3);
    modules[a][b] = bit;
    isFunction[a][b] = 1;
    modules[b][a] = bit;
    isFunction[b][a] = 1;
  }
}

function maskPredicate(mask, r, c) {
  switch (mask) {
    case 0: return (r + c) % 2 === 0;
    case 1: return r % 2 === 0;
    case 2: return c % 3 === 0;
    case 3: return (r + c) % 3 === 0;
    case 4: return (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0;
    case 5: return ((r * c) % 2) + ((r * c) % 3) === 0;
    case 6: return (((r * c) % 2) + ((r * c) % 3)) % 2 === 0;
    case 7: return (((r + c) % 2) + ((r * c) % 3)) % 2 === 0;
    default: return false;
  }
}

function penaltyScore(modules, size) {
  let score = 0;
  // Rule 1: runs of 5+
  for (let r = 0; r < size; r++) {
    let runColor = modules[r][0];
    let runLen = 1;
    for (let c = 1; c < size; c++) {
      if (modules[r][c] === runColor) {
        runLen++;
        if (runLen === 5) score += 3;
        else if (runLen > 5) score += 1;
      } else {
        runColor = modules[r][c];
        runLen = 1;
      }
    }
  }
  for (let c = 0; c < size; c++) {
    let runColor = modules[0][c];
    let runLen = 1;
    for (let r = 1; r < size; r++) {
      if (modules[r][c] === runColor) {
        runLen++;
        if (runLen === 5) score += 3;
        else if (runLen > 5) score += 1;
      } else {
        runColor = modules[r][c];
        runLen = 1;
      }
    }
  }
  // Rule 2: 2x2 blocks
  for (let r = 0; r < size - 1; r++) {
    for (let c = 0; c < size - 1; c++) {
      const v = modules[r][c];
      if (v === modules[r][c + 1] && v === modules[r + 1][c] && v === modules[r + 1][c + 1]) {
        score += 3;
      }
    }
  }
  // Rule 4: dark ratio
  let dark = 0;
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) dark += modules[r][c];
  }
  const total = size * size;
  const k = Math.abs(Math.floor((dark * 20 - total * 10) / total));
  score += k * 10;
  return score;
}

export function encodeQRMatrix(text) {
  const bytes = Buffer.from(String(text), "utf8");
  const version = selectVersion(bytes.length);
  const size = version * 4 + 17;
  const codewords = buildCodewords(bytes, version);

  const base = Array.from({ length: size }, () => new Uint8Array(size));
  const isFunction = Array.from({ length: size }, () => new Uint8Array(size));

  // Timing patterns
  for (let i = 0; i < size; i++) {
    const bit = i % 2 === 0 ? 1 : 0;
    base[6][i] = bit;
    isFunction[6][i] = 1;
    base[i][6] = bit;
    isFunction[i][6] = 1;
  }

  // Finder patterns
  drawFinder(base, isFunction, 0, 0, size);
  drawFinder(base, isFunction, 0, size - 7, size);
  drawFinder(base, isFunction, size - 7, 0, size);

  // Alignment patterns
  const centers = ALIGNMENT_PATTERNS[version];
  for (let i = 0; i < centers.length; i++) {
    for (let j = 0; j < centers.length; j++) {
      if ((i === 0 && j === 0) || (i === 0 && j === centers.length - 1) || (i === centers.length - 1 && j === 0)) {
        continue;
      }
      drawAlignment(base, isFunction, centers[i], centers[j]);
    }
  }

  // Reserve format & version bits
  drawFormatBits(base, isFunction, size, 0);
  drawVersionBits(base, isFunction, size, version);

  // Place data bits in zigzag
  let bitIdx = 0;
  const totalBits = codewords.length * 8;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < size; vert++) {
      for (let j = 0; j < 2; j++) {
        const c = right - j;
        const upward = ((right + 1) & 2) === 0;
        const r = upward ? size - 1 - vert : vert;
        if (!isFunction[r][c]) {
          let bit = 0;
          if (bitIdx < totalBits) {
            bit = (codewords[bitIdx >>> 3] >>> (7 - (bitIdx & 7))) & 1;
          }
          base[r][c] = bit;
          bitIdx++;
        }
      }
    }
  }

  // Choose best mask 0..7
  let bestMask = 0;
  let bestScore = Infinity;
  let bestMatrix = null;

  for (let mask = 0; mask < 8; mask++) {
    const candidate = base.map((row) => Uint8Array.from(row));
    for (let r = 0; r < size; r++) {
      for (let c = 0; c < size; c++) {
        if (!isFunction[r][c] && maskPredicate(mask, r, c)) {
          candidate[r][c] ^= 1;
        }
      }
    }
    drawFormatBits(candidate, isFunction, size, mask);
    const s = penaltyScore(candidate, size);
    if (s < bestScore) {
      bestScore = s;
      bestMask = mask;
      bestMatrix = candidate;
    }
  }

  return {
    version,
    size,
    mask: bestMask,
    modules: bestMatrix,
  };
}

export function renderQRTerminal(text, { quietZone = 2 } = {}) {
  const { size, modules } = encodeQRMatrix(text);
  const full = size + quietZone * 2;
  const isDark = (r, c) => {
    const mr = r - quietZone;
    const mc = c - quietZone;
    if (mr < 0 || mr >= size || mc < 0 || mc >= size) return false;
    return modules[mr][mc] === 1;
  };

  // Standard dark-on-white via inverted half blocks for reliable phone scanning in dark/light terminals:
  // Use ANSI black-on-white background so dark terminals still show crisp white quiet zone!
  const lines = [];
  for (let r = 0; r < full; r += 2) {
    let row = "\x1b[30;47m";
    for (let c = 0; c < full; c++) {
      const top = isDark(r, c);
      const bottom = r + 1 < full ? isDark(r + 1, c) : false;
      if (top && bottom) row += "█";
      else if (top && !bottom) row += "▀";
      else if (!top && bottom) row += "▄";
      else row += " ";
    }
    row += "\x1b[0m";
    lines.push(row);
  }
  return lines.join("\n");
}

export function renderQRSVG(text, { quietZone = 4, moduleSize = 6 } = {}) {
  const { size, modules } = encodeQRMatrix(text);
  const dim = (size + quietZone * 2) * moduleSize;
  const rects = [];
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      if (modules[r][c] === 1) {
        const x = (c + quietZone) * moduleSize;
        const y = (r + quietZone) * moduleSize;
        rects.push(`<rect x="${x}" y="${y}" width="${moduleSize}" height="${moduleSize}"/>`);
      }
    }
  }
  return [
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${dim} ${dim}" width="${dim}" height="${dim}" shape-rendering="crispEdges">`,
    `<rect width="100%" height="100%" fill="#ffffff"/>`,
    `<g fill="#000000">${rects.join("")}</g>`,
    `</svg>`,
  ].join("");
}
