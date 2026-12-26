// Kleine QR-maker: tekst als bytes, foutcorrectie L, versie 1 t/m 13.
const EC = [0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26];
const BLOCKS = [0, [19], [34], [55], [80], [108], [68, 68], [78, 78], [97, 97], [116, 116], [68, 68, 69, 69],
  [81, 81, 81, 81], [92, 92, 93, 93], [107, 107, 107, 107]];
const ALIGN = [[], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50], [6, 30, 54], [6, 32, 58], [6, 34, 62]];

const EXP = [], LOG = [];
for (let i = 0, x = 1; i < 255; i++) { EXP[i] = x; LOG[x] = i; x <<= 1; if (x > 255) x ^= 0x11d; }
const mul = (a, b) => (a && b ? EXP[(LOG[a] + LOG[b]) % 255] : 0);

function ecc(data, n) {
  let g = [1];
  for (let i = 0; i < n; i++) {
    const r = Array(g.length + 1).fill(0);
    g.forEach((c, j) => { r[j] ^= c; r[j + 1] ^= mul(c, EXP[i]); });
    g = r;
  }
  const r = [...data, ...Array(n).fill(0)];
  for (let i = 0; i < data.length; i++) {
    const lead = r[i];
    if (lead) g.forEach((c, j) => { r[i + j] ^= mul(c, lead); });
  }
  return r.slice(data.length);
}

function bch(v, poly, bits) {
  let r = v << bits;
  const top = 31 - Math.clz32(poly);
  while (r && 31 - Math.clz32(r) >= top) r ^= poly << (31 - Math.clz32(r) - top);
  return (v << bits) | r;
}

/** Vierkant raster van booleans (true = zwart). */
export function qr(text) {
  const bytes = [...new TextEncoder().encode(text)];
  const v = BLOCKS.findIndex((b, i) => i && b.reduce((a, x) => a + x, 0) * 8 >= 4 + (i < 10 ? 8 : 16) + bytes.length * 8);
  if (v < 0) throw new Error('Te lang voor een QR-code');
  const total = BLOCKS[v].reduce((a, x) => a + x, 0), bits = [];
  const put = (x, n) => { for (let i = n - 1; i >= 0; i--) bits.push((x >> i) & 1); };
  put(4, 4); put(bytes.length, v < 10 ? 8 : 16); bytes.forEach((b) => put(b, 8));
  for (let i = 0; i < 4 && bits.length < total * 8; i++) bits.push(0);
  while (bits.length % 8) bits.push(0);
  const data = [];
  for (let i = 0; i < bits.length; i += 8) data.push(parseInt(bits.slice(i, i + 8).join(''), 2));
  for (let i = 0; data.length < total; i++) data.push(i % 2 ? 0x11 : 0xec);

  let at = 0;
  const parts = BLOCKS[v].map((n) => data.slice(at, (at += n))), ecs = parts.map((p) => ecc(p, EC[v])), stream = [];
  for (let i = 0; i < Math.max(...BLOCKS[v]); i++) for (const p of parts) if (i < p.length) stream.push(p[i]);
  for (let i = 0; i < EC[v]; i++) for (const e of ecs) stream.push(e[i]);

  const N = 17 + 4 * v, M = Array.from({ length: N }, () => Array(N).fill(null));
  const set = (r, c, x) => { if (r >= 0 && c >= 0 && r < N && c < N) M[r][c] = !!x; };
  for (const [r0, c0] of [[0, 0], [0, N - 7], [N - 7, 0]]) {
    for (let r = -1; r < 8; r++) for (let c = -1; c < 8; c++) {
      const d = Math.max(Math.abs(r - 3), Math.abs(c - 3));
      set(r0 + r, c0 + c, d !== 2 && d !== 4);
    }
  }
  for (const r of ALIGN[v]) for (const c of ALIGN[v]) {
    if (M[r][c] != null) continue;
    for (let i = -2; i < 3; i++) for (let j = -2; j < 3; j++) set(r + i, c + j, Math.max(Math.abs(i), Math.abs(j)) !== 1);
  }
  for (let i = 8; i < N - 8; i++) { set(6, i, i % 2 === 0); set(i, 6, i % 2 === 0); }
  const format = (mask) => {
    const f = bch((1 << 3) | mask, 0x537, 10) ^ 0x5412, bit = (i) => (f >> i) & 1;
    for (let i = 0; i < 15; i++) {
      const p = i < 6 ? i : i < 8 ? i + 1 : N - 15 + i;
      set(p, 8, bit(i));
      const q = i < 8 ? N - 1 - i : i < 9 ? 7 : 14 - i;
      set(8, q, bit(i));
    }
    set(N - 8, 8, 1);
  };
  format(0);
  if (v >= 7) {
    const f = bch(v, 0x1f25, 12);
    for (let i = 0; i < 18; i++) { set(Math.floor(i / 3), N - 11 + (i % 3), (f >> i) & 1); set(N - 11 + (i % 3), Math.floor(i / 3), (f >> i) & 1); }
  }
  const free = M.map((r) => r.map((x) => x == null));
  let k = 0;
  for (let c = N - 1, up = true; c > 0; c -= 2, up = !up) {
    if (c === 6) c--;
    for (let i = 0; i < N; i++) for (const cc of [c, c - 1]) {
      const r = up ? N - 1 - i : i;
      if (free[r][cc]) { M[r][cc] = !!((stream[k >> 3] >> (7 - (k & 7))) & 1); k++; }
    }
  }
  // Vast masker 0; voor deze korte teksten ruim voldoende leesbaar.
  for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) if (free[r][c] && (r + c) % 2 === 0) M[r][c] = !M[r][c];
  return M;
}

export function qrSvg(text) {
  const m = qr(text), n = m.length + 8;
  const d = m.flatMap((row, r) => row.map((x, c) => (x ? `M${c + 4} ${r + 4}h1v1h-1z` : ''))).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${n} ${n}" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h${n}v${n}H0z"/><path d="${d}"/></svg>`;
}
