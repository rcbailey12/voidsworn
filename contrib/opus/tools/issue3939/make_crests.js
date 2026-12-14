// Issue 3939: writes the six locked faction crests to godot/portraits/crests/faction_<id>.svg.
// node contrib/opus/tools/issue3939/make_crests.js
// Flat stencil only: forged silver plus one faction accent, transparent background, plain paths and circles (ThorVG safe).
'use strict';
const fs = require('fs');
const path = require('path');

const OUT = path.join(__dirname, '..', '..', '..', '..', 'godot', 'portraits', 'crests');
const SILVER = '#e4e9ef';
const f = (n) => (Math.round(n * 10) / 10).toString();
const rad = (d) => (d * Math.PI) / 180;
const pt = (cx, cy, r, deg) => [cx + r * Math.cos(rad(deg)), cy + r * Math.sin(rad(deg))];
const poly = (pts) => 'M' + pts.map((p) => f(p[0]) + ' ' + f(p[1])).join(' L') + ' Z';
const svg = (title, body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">\n<title>${title}</title>\n${body.join('\n')}\n</svg>\n`;

// A tapered arc (crescent): pointed at both ends, thickest at the middle. Angles in degrees, y down.
function crescent(cx, cy, r, a1, a2, tmax, n = 40, skew = 0.5, bias = 0.8) {
  const outer = [];
  const inner = [];
  for (let i = 0; i <= n; i++) {
    const u = i / n;
    const a = a1 + (a2 - a1) * u;
    // profile peaks at u = skew
    const t = tmax * Math.sin(Math.PI * (u < skew ? (u / skew) * 0.5 : 0.5 + ((u - skew) / (1 - skew)) * 0.5));
    // bias > 0.5 grows the crescent outward, so its inner edge still bows like the outer one
    outer.push(pt(cx, cy, r + t * bias, a));
    inner.push(pt(cx, cy, r - t * (1 - bias), a));
  }
  return poly(outer.concat(inner.reverse()));
}

// An annular sector (flat ends).
function sector(cx, cy, r1, r2, a1, a2, n = 24) {
  const o = [];
  const i = [];
  for (let k = 0; k <= n; k++) {
    const a = a1 + ((a2 - a1) * k) / n;
    o.push(pt(cx, cy, r2, a));
    i.push(pt(cx, cy, r1, a));
  }
  return poly(o.concat(i.reverse()));
}

const circle = (cx, cy, r) => `M${f(cx - r)} ${f(cy)} A${f(r)} ${f(r)} 0 1 0 ${f(cx + r)} ${f(cy)} A${f(r)} ${f(r)} 0 1 0 ${f(cx - r)} ${f(cy)} Z`;

// ---------------------------------------------------------------- Sunward Crusade (voidsworn): Vex chest patch
function voidsworn() {
  const AMBER = '#d89038';
  const cx = 256;
  const cy = 262;   // the horizon line of the half sun
  const b = [];
  // nine tapered rays, long and short in turn
  for (let i = 0; i < 9; i++) {
    const a = 180 + i * 22.5;
    const long = i % 2 === 0;
    const r0 = 108;
    const r1 = i === 4 ? 206 : long ? 190 : 160;
    const hw = long ? 10 : 8;
    const base = pt(cx, cy, r0, a);
    const tip = pt(cx, cy, r1, a);
    const nx = -Math.sin(rad(a));
    const ny = Math.cos(rad(a));
    let p1 = [base[0] + nx * hw, base[1] + ny * hw];
    let p2 = [base[0] - nx * hw, base[1] - ny * hw];
    // the two horizon rays sit on the line, flat side down
    if (i === 0) p1 = [base[0], cy], p2 = [base[0], cy - 2 * hw];
    if (i === 8) p1 = [base[0], cy - 2 * hw], p2 = [base[0], cy];
    const t = i === 0 || i === 8 ? [tip[0], cy] : tip;
    b.push(`<path d="${poly([p1, t, p2])}" fill="${SILVER}"/>`);
  }
  // the sun: an amber dome with a forged-silver face set high and right, so amber shows as a rim and a band at the horizon
  b.push(`<path d="M${cx - 94} ${cy} A94 94 0 0 1 ${cx + 94} ${cy} Z" fill="${AMBER}"/>`);
  b.push(`<path d="M${cx - 80} ${cy - 9} A86 86 0 0 1 ${cx + 92} ${cy - 9} Z" fill="${SILVER}"/>`);
  // the chain: two whole links (outlines) and a snapped edge-on middle link (two bars with jagged broken ends)
  const ly = 384;
  const link = (lx) => {
    const w = 140, h = 80, t = 20;
    const x0 = lx - w / 2, y0 = ly - h / 2, r = h / 2;
    const ri = r - t;
    const outer = `M${x0 + r} ${y0} H${x0 + w - r} A${r} ${r} 0 0 1 ${x0 + w - r} ${y0 + h} H${x0 + r} A${r} ${r} 0 0 1 ${x0 + r} ${y0} Z`;
    const inner = `M${x0 + r} ${y0 + t} H${x0 + w - r} A${ri} ${ri} 0 0 1 ${x0 + w - r} ${y0 + h - t} H${x0 + r} A${ri} ${ri} 0 0 1 ${x0 + r} ${y0 + t} Z`;
    return `<path d="${outer} ${inner}" fill="${SILVER}" fill-rule="evenodd"/>`;
  };
  b.push(link(124));
  b.push(link(388));
  // the two severed arms kick up and out around an open dark gap; each broken end carries its own amber fracture
  // tip and one loose shard, and nothing crosses the centre, so the snap still reads at 32 px
  const y0 = ly - 16, y1 = ly + 16;
  const leftJag = [[226, y0], [212, ly - 5], [228, ly + 3], [214, y1]];
  const rightJag = [[286, y0], [300, ly - 5], [284, ly + 3], [298, y1]];
  const jag = (pts) => pts.map((p) => f(p[0]) + ' ' + f(p[1])).join(' L');
  b.push(`<g transform="rotate(-22 172 ${ly})">`);
  b.push(`<path d="M172 ${y0} L${jag(leftJag)} L172 ${y1} A16 16 0 0 1 172 ${y0} Z" fill="${SILVER}"/>`);
  b.push(`<path d="M${jag(leftJag)}" fill="none" stroke="${AMBER}" stroke-width="7" stroke-linejoin="miter"/>`);
  b.push(`<path d="${poly([[234, ly - 22], [246, ly - 34], [240, ly - 14]])}" fill="${AMBER}"/>`);
  b.push(`</g>`);
  b.push(`<g transform="rotate(22 340 ${ly})">`);
  b.push(`<path d="M340 ${y0} L${jag(rightJag)} L340 ${y1} A16 16 0 0 0 340 ${y0} Z" fill="${SILVER}"/>`);
  b.push(`<path d="M${jag(rightJag)}" fill="none" stroke="${AMBER}" stroke-width="7" stroke-linejoin="miter"/>`);
  b.push(`<path d="${poly([[278, ly - 22], [266, ly - 34], [272, ly - 14]])}" fill="${AMBER}"/>`);
  b.push(`</g>`);
  return svg('Sunward Crusade', b);
}

// ---------------------------------------------------------------- Meridian Directorate (hegemony): Kassar collar pin
function hegemony() {
  const BLUE = '#5fa0ff';
  const cx = 256, cy = 256, R = 176;
  const b = [];
  const nodeR = 28;   // node outer radius
  const gap = 2 * Math.asin((nodeR + 10) / (2 * R)) * (180 / Math.PI);
  for (let k = 0; k < 5; k++) {
    const a1 = -90 + k * 72 + gap;
    const a2 = -90 + (k + 1) * 72 - gap;
    b.push(`<path d="${sector(cx, cy, R - 9, R + 9, a1, a2, 32)}" fill="${SILVER}"/>`);
  }
  for (let k = 0; k < 5; k++) {
    const [x, y] = pt(cx, cy, R, -90 + k * 72);
    b.push(`<path d="${circle(x, y, nodeR)} ${circle(x, y, nodeR - 10)}" fill="${SILVER}" fill-rule="evenodd"/>`);
    b.push(`<circle cx="${f(x)}" cy="${f(y)}" r="12" fill="${BLUE}"/>`);
  }
  // the wedge: a solid downward arrow
  b.push(`<path d="M182 160 L330 160 L256 412 Z" fill="${SILVER}"/>`);
  return svg('Meridian Directorate', b);
}

// ---------------------------------------------------------------- Glasswrights (ithar): Aelith robe pin
function ithar() {
  const MINT = '#8be8d8';
  const b = [];
  const lx = 214, top = 94, bot = 418, hw = 66;
  const h = (bot - top) / 2;
  const R = (h * h + hw * hw) / (2 * hw);
  // the beam enters from the left and runs to the far side of the lens
  b.push(`<path d="M24 247 H${lx + hw} V265 H24 Z" fill="${SILVER}"/>`);
  // five tight rays fan out from where the beam leaves the lens
  const ox = lx + hw + 4, oy = 256;
  for (let i = 0; i < 5; i++) {
    const dy = (i - 2) * 46;
    const tx = 482, ty = oy + dy;
    const ang = Math.atan2(ty - oy, tx - ox);
    const nx = -Math.sin(ang), ny = Math.cos(ang);
    const w0 = 4, w1 = 7;
    b.push(`<path d="${poly([[ox + nx * w0, oy + ny * w0], [tx + nx * w1, ty + ny * w1], [tx - nx * w1, ty - ny * w1], [ox - nx * w0, oy - ny * w0]])}" fill="${MINT}"/>`);
  }
  // the almond lens
  b.push(`<path d="M${lx} ${top} A${f(R)} ${f(R)} 0 0 0 ${lx} ${bot} A${f(R)} ${f(R)} 0 0 0 ${lx} ${top} Z" fill="none" stroke="${SILVER}" stroke-width="22" stroke-linejoin="miter" stroke-miterlimit="12"/>`);
  // the hairline facet cracks (mapped from the Aelith pin)
  const cracks = [
    [[205, 128], [213, 188], [160, 214]],
    [[213, 188], [246, 228], [275, 212]],
    [[246, 228], [240, 256]],
    [[218, 256], [214, 298], [160, 324]],
    [[214, 298], [238, 384]],
  ];
  for (const c of cracks) {
    b.push(`<path d="M${c.map((p) => p.join(' ')).join(' L')}" fill="none" stroke="${SILVER}" stroke-width="8" stroke-linejoin="miter" stroke-linecap="round"/>`);
  }
  return svg('Glasswrights', b);
}

// ---------------------------------------------------------------- Ashfall Hullbreakers (corsair): salvage ring and claw slashes
function corsair() {
  const RUST = '#d85a3a';
  const cx = 256, cy = 256;
  const b = [];
  // two arcs of riveted armour plate, each cut into four plates by notches, heavy and light plates in turn
  const halves = [[45 + 20, 225 - 20], [225 + 20, 405 - 20]];
  for (const [s, e] of halves) {
    const n = 4, notch = 5;
    const step = (e - s - notch * (n - 1)) / n;
    for (let k = 0; k < n; k++) {
      const a1 = s + k * (step + notch);
      const a2 = a1 + step;
      const heavy = k % 2 === 0;
      b.push(`<path d="${sector(cx, cy, 150, heavy ? 192 : 182, a1, a2, 20)}" fill="${SILVER}"/>`);
    }
  }
  // the two bracket tabs where the ring breaks: clamps pointing outward with one rivet hole each
  for (const a of [45, 225]) {
    const d = [Math.cos(rad(a)), Math.sin(rad(a))];
    const nrm = [-d[1], d[0]];
    const P = (r, s) => [cx + d[0] * r + nrm[0] * s, cy + d[1] * r + nrm[1] * s];
    const shape = [P(138, -30), P(138, 30), P(186, 30), P(222, 20), P(208, 0), P(222, -20), P(186, -30)];
    const [hx, hy] = P(172, 0);
    b.push(`<path d="${poly(shape)} ${circle(hx, hy, 9)}" fill="${SILVER}" fill-rule="evenodd"/>`);
  }
  // drifting salvage shards: four-point sparks
  const spark = (x, y, s) => poly([[x, y - s], [x + s * 0.28, y - s * 0.28], [x + s, y], [x + s * 0.28, y + s * 0.28], [x, y + s], [x - s * 0.28, y + s * 0.28], [x - s, y], [x - s * 0.28, y - s * 0.28]]);
  for (const [x, y, s] of [[200, 160, 16], [164, 214, 12], [312, 352, 16], [348, 298, 12]]) {
    b.push(`<path d="${spark(x, y, s)}" fill="${SILVER}"/>`);
  }
  // three bold parallel claw slashes, lower left to upper right, tapered at both ends
  const ang = rad(-52);
  const d = [Math.cos(ang), Math.sin(ang)];
  const nrm = [-d[1], d[0]];
  for (const [off, len, shift] of [[-60, 290, 22], [0, 360, 34], [60, 290, 22]]) {
    const mx = cx + nrm[0] * off + d[0] * shift, my = cy + nrm[1] * off + d[1] * shift;
    const p0 = [mx - d[0] * len / 2, my - d[1] * len / 2];
    const p1 = [mx + d[0] * len / 2, my + d[1] * len / 2];
    const w = 26;
    const cA = [mx + nrm[0] * w, my + nrm[1] * w];
    const cB = [mx - nrm[0] * w, my - nrm[1] * w];
    b.push(`<path d="M${f(p0[0])} ${f(p0[1])} Q${f(cA[0])} ${f(cA[1])} ${f(p1[0])} ${f(p1[1])} Q${f(cB[0])} ${f(cB[1])} ${f(p0[0])} ${f(p0[1])} Z" fill="${RUST}"/>`);
  }
  return svg('Ashfall Hullbreakers', b);
}

// ---------------------------------------------------------------- The Chorus (chorus): pulsing hive spiral
function chorus() {
  const GOLD = '#c8d66b';
  const cx = 256, cy = 256;
  const b = [];
  // six double resonant wave arcs, kept lean so dark breathing room separates them from the tendrils at 32 px
  for (let k = 0; k < 6; k++) {
    const a = -90 + k * 60;
    b.push(`<path d="${crescent(cx, cy, 206, a - 24, a + 24, 21)}" fill="${SILVER}"/>`);
    b.push(`<path d="${crescent(cx, cy, 164, a - 19, a + 19, 17)}" fill="${SILVER}"/>`);
  }
  // three bio-tendrils sweeping out from the core, thick in the body and pointed at both ends
  for (let k = 0; k < 3; k++) {
    const a0 = -150 + k * 120;
    const outer = [];
    const inner = [];
    const n = 56;
    for (let i = 0; i <= n; i++) {
      const u = i / n;
      const a = a0 + u * 175;
      const r = 60 + 78 * Math.pow(u, 1.2);
      const t = 27 * Math.pow(Math.sin(Math.PI * Math.pow(u, 0.75)), 0.85);
      outer.push(pt(cx, cy, r + t * 0.5, a));
      inner.push(pt(cx, cy, r - t * 0.5, a));
    }
    b.push(`<path d="${poly(outer.concat(inner.reverse()))}" fill="${SILVER}"/>`);
  }
  b.push(`<circle cx="${cx}" cy="${cy}" r="38" fill="${GOLD}"/>`);
  for (let k = 0; k < 3; k++) {
    const [x, y] = pt(cx, cy, 104, -78 + k * 120);
    b.push(`<circle cx="${f(x)}" cy="${f(y)}" r="12" fill="${GOLD}"/>`);
  }
  return svg('The Chorus', b);
}

// ---------------------------------------------------------------- Eclipse (deathless): siphoned hollow sun
function deathless() {
  const GOLD = '#e6c878';
  const CORE = '#080a0f';
  const cx = 256, cy = 252;
  const ey = cy + 10;
  const rx = 240;
  const b = [];
  const halfEllipse = (ryO, ryI, lower) => {
    const sweepO = lower ? 0 : 1;
    const sweepI = lower ? 1 : 0;
    return `M${cx - rx} ${ey} A${rx} ${ryO} 0 0 ${sweepO} ${cx + rx} ${ey} A${rx} ${ryI} 0 0 ${sweepI} ${cx - rx} ${ey} Z`;
  };
  // the lensing halo behind the sun (its far half)
  b.push(`<path d="${halfEllipse(34, 20, false)}" fill="${SILVER}"/>`);
  // the hollow sun: forged-silver ring around a pitch-black core
  b.push(`<circle cx="${cx}" cy="${cy}" r="122" fill="${SILVER}"/>`);
  b.push(`<circle cx="${cx}" cy="${cy}" r="96" fill="${CORE}"/>`);
  // the inner gold rim over the upper half
  b.push(`<path d="${sector(cx, cy, 72, 82, 196, 344, 40)}" fill="${GOLD}"/>`);
  // the star-siphon spike, top and bottom
  b.push(`<path d="M${cx} 34 Q${cx + 5} 130 ${cx + 16} ${cy - 74} L${cx - 16} ${cy - 74} Q${cx - 5} 130 ${cx} 34 Z" fill="${GOLD}"/>`);
  b.push(`<path d="M${cx - 15} ${ey + 30} L${cx + 15} ${ey + 30} Q${cx + 5} ${ey + 120} ${cx} 482 Q${cx - 5} ${ey + 120} ${cx - 15} ${ey + 30} Z" fill="${GOLD}"/>`);
  // the near half of the halo, in front of the sun
  b.push(`<path d="${halfEllipse(52, 26, true)}" fill="${SILVER}"/>`);
  return svg('Eclipse', b);
}

const out = { voidsworn, hegemony, ithar, corsair, chorus, deathless };
for (const [id, fn] of Object.entries(out)) {
  fs.writeFileSync(path.join(OUT, `faction_${id}.svg`), fn());
  console.log('wrote', `faction_${id}.svg`);
}
