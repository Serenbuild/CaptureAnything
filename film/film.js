// 画面：t 秒的样子只由 t 决定。?ui=zh 换成中文界面，字幕不变。
import { clamp, lerp, seg } from '/core/lib.js';
import { DUR, CAPS, SWEEP, SCROLL, HOPS, MARKS, SLAM, CELLS, KEYS, EV, THEME, LATE, SKINS, TINTS } from './timeline.js';

const ZH = new URLSearchParams(location.search).get('ui') === 'zh';
const L = (zh, en) => ZH ? zh : en;
const W = innerWidth, H = innerHeight, BAND = 234;
const canvas = document.getElementById('c'); canvas.width = W; canvas.height = H;
const g = canvas.getContext('2d', { alpha: false });
g.textBaseline = 'alphabetic'; g.fontKerning = 'normal'; g.textRendering = 'geometricPrecision';

// 应用默认皮肤「玫瑰轻语」的颜色。信号色只给截图框和按下的键。
// band 是字幕区：要和应用窗口的背景 #fff7fa 分得开，不然字幕像直接写在窗口上。
const C = { band: '#f4cbd9', page: '#fff7fa', paper: '#ffffff', tint: '#fff0f5', soft: '#f9dce7', rule: '#e8d4dd', ink: '#39252e', quiet: '#916d7d',
            grey: '#d9c3cd', accent: '#d1244f', red: '#ff3b30', blue: 'rgba(0,122,255,.32)', bar: '#1b1b1b' };
// 应用的四款皮肤，颜色照抄 App/Theme.swift；换肤那一段整张画面都用它们。
const LOOKS = [
  { key: 'rose', en: ['Rose', 'Whisper'], zh: '玫瑰轻语', band: C.band, page: C.page, tint: C.tint, soft: C.soft, rule: C.rule, ink: C.ink, quiet: C.quiet, grey: C.grey, accent: C.accent },
  { key: 'parasol', en: ['Fields', 'of Light'], zh: '晴光漫野', band: '#b3d8ec', page: '#f2f8f9', tint: '#e5f3fa', soft: '#cde7f5', rule: '#d6dee4', ink: '#263039', quiet: '#4c5b66', grey: '#b9cdd8', accent: '#35728e' },
  { key: 'monochrome', en: ['Moonlit', 'Ink'], zh: '月下墨影', band: '#18181b', page: '#09090b', tint: '#27272a', soft: '#3f3f46', rule: '#3f3f46', ink: '#fafafa', quiet: '#b0b0ba', grey: '#71717a', accent: '#fafafa' },
  { key: 'pine', en: ['Pine', 'Spring'], zh: '松林清泉', band: '#a9dac7', page: '#ffffff', tint: '#e5f5ee', soft: '#c5e8dc', rule: '#e1ebe6', ink: '#20332d', quiet: '#63756e', grey: '#b2cfc4', accent: '#16745c' },
];
const PRESETS = ['#00c7be', '#ff3b30', '#ff9500', '#34c759', '#007aff', '#af52de'];
const wear = k => { const { band, page, tint, soft, rule, ink, quiet, grey, accent } = LOOKS[k % 4]; Object.assign(C, { band, page, tint, soft, rule, ink, quiet, grey, accent }); };

// —— 运动：只有两种，精确缓动和匀速 ——
const bez = (() => {                                   // cubic-bezier(.7,0,.2,1)
  const f = (a, b, u) => 3 * a * u * (1 - u) ** 2 + 3 * b * u * u * (1 - u) + u ** 3;
  return x => {
    x = clamp(x); if (x === 0 || x === 1) return x;
    let a = 0, b = 1; for (let i = 0; i < 24; i++) { const m = (a + b) / 2; f(.7, .2, m) < x ? a = m : b = m; }
    return f(0, 1, (a + b) / 2);
  };
})();
const snap = (t, land, d = .25) => bez(seg(t, land - d, land));   // 提前出发，正好落在拍子上
const go = (t, start, d = .25) => bez(seg(t, start, start + d));  // 按键之后才发生的事

// —— 画图 ——
const font = (size, weight = 500, zh = ZH) => `${weight} ${size}px ${zh ? 'Noto, Inter' : 'Inter, Noto'}`;
function text(s, x, y, size, color = C.ink, weight = 500, align = 'left', zh = ZH) {
  g.font = font(size, weight, zh); g.letterSpacing = !zh && size >= 40 ? `${-.02 * size}px` : '0px';
  g.fillStyle = color; g.textAlign = align; g.fillText(s, x, y);
}
const width = (s, size, weight = 500, zh = ZH) => { g.font = font(size, weight, zh); g.letterSpacing = !zh && size >= 40 ? `${-.02 * size}px` : '0px'; return g.measureText(s).width; };
const fill = (x, y, w, h, color, r = 0) => { g.fillStyle = color; if (!r) return g.fillRect(x, y, w, h); g.beginPath(); g.roundRect(x, y, w, h, r); g.fill(); };
const stroke = (x, y, w, h, color, line, r = 0) => { g.strokeStyle = color; g.lineWidth = line; g.beginPath(); g.roundRect(x, y, w, h, r); g.stroke(); };
const clip = (x, y, w, h, body, r = 0) => { g.save(); g.beginPath(); g.roundRect(x, y, w, h, r); g.clip(); body(); g.restore(); };
const mix = (a, b, u) => ({ x: lerp(a.x, b.x, u), y: lerp(a.y, b.y, u), w: lerp(a.w, b.w, u), h: lerp(a.h, b.h, u) });

// —— 桌面，单位是点 ——
const WIN = {
  D: { x: -70, y: 60, w: 390, h: 280 }, P: { x: -70, y: 400, w: 390, h: 340 }, N: { x: 380, y: 150, w: 640, h: 380 },
  E: { x: 380, y: 600, w: 640, h: 330 }, B: { x: 1100, y: 40, w: 520, h: 450 }, C: { x: 1100, y: 550, w: 520, h: 390 },
};
const VIEW = { x: 1100, y: 74, w: 520, h: 416 };        // 长页能滚动的部分
const PAGE = 416 + 203 * SCROLL.length;                 // 整页多高
const NOTE = {
  title: L('客户回访记录', 'Customer notes'),
  lines: [L('周五之前把报价单发给王女士', 'Send the quote to Ms. Wang by Friday'), L('新版页面的反馈不错', 'The new page got good feedback'),
          L('联系电话：13800138000', 'Phone: 138 0013 8000'), L('邮箱：demo@example.com', 'Email: demo@example.com')],
};
const LINE = i => WIN.N.y + 134 + i * 48, LEFT = WIN.N.x + 40, NUM = 28;

/// 世界的钟：2 秒停住，30 秒回车后接着走，36.25 再停一下取长图，56 重新开始，58.5 又被按停。
const world = t => t < 2 ? t : t < 30 ? 2 : t < 36.25 ? t - 28 : t < 56 ? 8.25 + Math.max(0, t - 37) : Math.min(t, 58.5) - 56 + 3;
/// 压暗：停住是 .25，有了框是 .42，和应用里一样。
const shade = t => t < 2 ? 0 : t < 4 ? .25 : t < 30 ? .42 : t < 36.25 ? .42 * (1 - go(t, 30, .25)) : t < 37 ? .42 : t < 58.5 ? 0 : .25;

function frameOf(name) {
  const w = WIN[name];
  fill(w.x, w.y, w.w, w.h, C.paper, 9);
  g.save(); g.beginPath(); g.roundRect(w.x, w.y, w.w, w.h, 9); g.clip(); fill(w.x, w.y, w.w, 34, C.tint); g.restore();
  for (let i = 0; i < 3; i++) { g.fillStyle = C.grey; g.beginPath(); g.arc(w.x + 18 + i * 17, w.y + 17, 5, 0, 7); g.fill(); }
  stroke(w.x, w.y, w.w, w.h, C.rule, 1.2, 9);
}
function note(c, marks = 99, covers = 0) {               // 记录窗口，连同画上去的标注
  const { x, y } = WIN.N;
  frameOf('N');
  text(NOTE.title, LEFT, y + 92, 30, C.ink, 700);
  NOTE.lines.forEach((s, i) => { text(`${i + 1}.`, LEFT, LINE(i) + 7, 20, C.quiet, 500, 'left', false); text(s, LEFT + NUM, LINE(i) + 7, 20); });
  // 第五行正打到一半，就被按停了
  const typed = L('下次通话：周', 'Next call: Tu'), n = Math.round(clamp(c / 1.8) * typed.length);
  text('5.', LEFT, LINE(4) + 7, 20, C.quiet, 500, 'left', false); text(typed.slice(0, n), LEFT + NUM, LINE(4) + 7, 20);
  fill(LEFT + NUM + width(typed.slice(0, n), 20) + 2, LINE(4) - 11, 2, 22, C.ink);
  drawMarks(marks); drawCovers(covers);
}
function drawMarks(t) {
  const tw = width(NOTE.title, 30, 700);
  g.lineCap = g.lineJoin = 'round';
  let u = snap(t, MARKS.rect, .4);
  if (u > 0) stroke(LEFT - 14, WIN.N.y + 60, (tw + 28) * u, 46 * u, C.red, 4);
  u = snap(t, MARKS.arrow, .4);
  if (u > 0) {                                           // 和应用一样，箭杆由细到粗
    const end = { x: LEFT + NUM + width(NOTE.lines[0], 20) + 14, y: LINE(0) - 2 }, a = { x: end.x + 150, y: end.y - 72 };
    const b = { x: lerp(a.x, end.x, u), y: lerp(a.y, end.y, u) }, th = Math.atan2(b.y - a.y, b.x - a.x), len = Math.hypot(b.x - a.x, b.y - a.y);
    if (len > 24) { g.save(); g.translate(b.x, b.y); g.rotate(th); g.fillStyle = C.red; g.beginPath(); g.moveTo(0, 0); g.lineTo(-24, -13); g.lineTo(-19, -5); g.lineTo(-len, -1.2); g.lineTo(-len, 1.2); g.lineTo(-19, 5); g.lineTo(-24, 13); g.closePath(); g.fill(); g.restore(); }
  }
  u = snap(t, MARKS.oval, .4);
  if (u > 0) {
    const key = L('反馈不错', 'good feedback'), s = NOTE.lines[1], x0 = LEFT + NUM + width(s.slice(0, s.indexOf(key)), 20), w = width(key, 20);
    g.strokeStyle = C.red; g.lineWidth = 4; g.beginPath(); g.ellipse(x0 + w / 2, LINE(1), w / 2 + 5, 21, 0, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * u); g.stroke();
  }
  [MARKS.one, MARKS.two].forEach((at, i) => {
    const s = snap(t, at, .15); if (!s) return;
    g.fillStyle = C.red; g.beginPath(); g.arc(LEFT + 7, LINE(i), 14 * s, 0, 7); g.fill();
    if (s > .8) text(String(i + 1), LEFT + 7, LINE(i) + 6, 17, '#fff', 700, 'center', false);
  });
}
const cover = i => ({ x: LEFT - 5, y: LINE(i + 2) - 17, w: NUM + width(NOTE.lines[i + 2], 20) + 11, h: 34 });
function drawCovers(t) {
  SLAM.forEach((at, i) => {
    const u = snap(t, at, .1); if (!u) return;
    const r = cover(i); fill(r.x, r.y, r.w * u, r.h, '#000');
    if (t < 29 && t >= at) stroke(r.x, r.y, r.w, r.h, C.accent, 2);   // 待确认的样子
  });
}
function desk(t) {
  const c = world(t), beat = Math.floor(c / .25), step = bez(seg(c - beat * .25, 0, .2));
  // 图表：每半拍长一根
  frameOf('D');
  for (let i = 0; i < 9; i++) {
    const h = k => 30 + 150 * Math.abs(Math.sin(i * 1.7 + k * .9)) * (.55 + .45 * Math.sin(k * .37 + i)), v = lerp(h(beat), h(beat + 1), step);
    fill(WIN.D.x + 28 + i * 38, WIN.D.y + 256 - v, 26, v, i === 6 ? C.ink : C.grey);
  }
  // 播放器：匀速的播放头
  frameOf('P');
  const p = WIN.P, f = (c * .11 + .12) % 1;
  fill(p.x + 28, p.y + 60, 334, 188, C.soft);
  clip(p.x + 28, p.y + 60, 334, 188, () => { for (let i = -1; i < 7; i++) fill(p.x + 28 + ((i * 70 + c * 88) % 490), p.y + 60, 35, 188, C.grey); });
  fill(p.x + 28, p.y + 278, 334, 4, C.rule); fill(p.x + 28, p.y + 278, 334 * f, 4, C.ink); fill(p.x + 24 + 334 * f, p.y + 270, 6, 20, C.ink);
  const sec = Math.floor(f * 180); text(`${Math.floor(sec / 60)}:${String(sec % 60).padStart(2, '0')}`, p.x + 28, p.y + 316, 15, C.quiet, 500, 'left', false);
  // 日程：色块一格一格换位置
  frameOf('E');
  const e = WIN.E;
  for (let r = 0; r < 5; r++) {
    fill(e.x + 30, e.y + 62 + r * 50, 580, 1, C.rule);
    const from = (r * 3 + beat * (r % 2 ? 1 : 2)) % 9, to = (r * 3 + (beat + 1) * (r % 2 ? 1 : 2)) % 9, x = to < from ? to : lerp(from, to, step);
    fill(e.x + 30 + x * 52, e.y + 72 + r * 50, 164, 30, r === 2 ? C.ink : C.grey);
  }
  chat(t, c);
  // 长页：开场时自己在滚
  frameOf('B');
  const off = t < 31 ? Math.min(c * 120, 700) : t < 56 ? scrolled(t) : c * 120;
  clip(VIEW.x, VIEW.y, VIEW.w, VIEW.h - 1, () => page(VIEW.x, VIEW.y - off, off, off + VIEW.h), 0);
  stroke(WIN.B.x, WIN.B.y, WIN.B.w, WIN.B.h, C.rule, 1.2, 9);
  note(t < 56 ? c : 9, t < 30 ? t : 0, t < 30 ? t : 0);   // 标注只在图里，原来的窗口没动过
}
const scrolled = t => 203 * SCROLL.reduce((s, at) => s + go(t, at, .38), 0);

const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const NEWS = [['新年第一版', 'First release'], ['搜索变快了', 'Faster search'], ['深色外观', 'Dark theme'], ['拖动排序', 'Drag to sort'], ['导出选尺寸', 'Export sizes'], ['夏季修补', 'Summer fixes'],
  ['列表分组', 'Grouped lists'], ['离线也能用', 'Works offline'], ['更清楚的提示', 'Clearer errors'], ['自定快捷键', 'Your shortcuts'], ['启动快一半', 'Starts faster'], ['谢谢你', 'Thank you']];
function page(x, y, from = 0, to = PAGE) {                // 一整年的更新，每个月一段
  fill(x, y, VIEW.w, PAGE, C.paper);
  if (from < 160) text(L('这一年', 'This year'), x + 32, y + 104, 64, C.ink, 700);
  const h = (PAGE - 160) / 12;
  for (let i = 0; i < 12; i++) {
    const top = y + 150 + i * h; if (150 + (i + 1) * h < from || 150 + i * h > to) continue;
    fill(x + 32, top, VIEW.w - 64, 1.5, C.rule);
    text(String(i + 1), x + 28, top + 108, 104, i % 5 === 1 ? C.ink : C.grey, 800, 'left', false);
    text(L(...NEWS[i]), x + 196, top + 50, 27, C.ink, 700);
    text(MONTHS[i], x + 196, top + 78, 15, C.quiet, 500, 'left', false);
    for (let k = 0; k < 12; k++) fill(x + 196 + k * 24, top + 150 - (12 + ((k * 7 + i * 5) % 11) * 4.4), 16, 12 + ((k * 7 + i * 5) % 11) * 4.4, k === i ? C.ink : C.soft);
  }
}
const BUBBLE = { x: WIN.C.x + 218, y: WIN.C.y + 104, w: 278, h: 165 };
function chat(t, c) {
  frameOf('C');
  const w = WIN.C, q = L('那页记录发我一下？', 'Can you send me that note?');
  fill(w.x + 24, w.y + 54, width(q, 17) + 32, 38, C.tint, 6); text(q, w.x + 40, w.y + 79, 17);
  const input = w.y + 338;
  if (t >= 32.25 && t < 56) shot(BUBBLE);
  const dots = (x, y, k) => { for (let i = 0; i < 3; i++) fill(x + i * 14, y - (k === i ? 5 : 0), 8, 8, C.quiet); };
  if (t < 32 || t >= 56) dots(w.x + 40, w.y + 118, Math.floor(c / .25) % 3);
  if (t >= 33 && t < 34) { fill(w.x + 24, w.y + 284, 70, 38, C.tint, 6); dots(w.x + 41, w.y + 299, Math.floor(t / .25) % 3); }
  if (t >= 34 && t < 56) { const s = L('收到，谢谢！', 'Got it, thanks!'), bw = width(s, 17) + 32; clip(w.x + 24, w.y + 284, bw * go(t, 34, .15), 38, () => { fill(w.x + 24, w.y + 284, bw, 38, C.tint, 6); text(s, w.x + 40, w.y + 309, 17); }); }
  stroke(w.x + 24, input, w.w - 48, 36, C.rule, 1.2, 6);
  if (Math.floor(t * 2) % 2 === 0) fill(w.x + 38, input + 9, 2, 18, C.quiet);
}
/// 复制出去的那张图：同一个窗口，缩到 r 里。
function shot(r) {
  const s = r.w / WIN.N.w;
  g.save(); g.translate(r.x, r.y); g.scale(s, s); g.translate(-WIN.N.x, -WIN.N.y); note(2, 99, 99); g.restore();
  stroke(r.x, r.y, r.w, r.h, C.rule, 1.2, 9 * s);
}

// —— 截图框 ——
const DRAGGED = { x: 380, y: 150, w: 500, h: 318 };
function selection(t) {
  if (t < 4 || t >= 30 && t < 36.25) return null;
  if (t < 30) {
    let r = WIN.D; for (const [at, w] of HOPS) r = mix(r, WIN[w], w === 'D' ? 1 : snap(t, at, .14));
    return mix(mix(r, DRAGGED, go(t, 8, .5)), WIN.N, go(t, 9, .5));
  }
  return t < 42.5 ? VIEW : null;
}
function lasso(r, t, z) {
  const picked = t >= 6 && t < 30 || t >= 36.5, live = t >= 37, w = picked ? 1.8 : 3.4;
  g.strokeStyle = 'rgba(0,0,0,.35)'; g.lineWidth = w + 2; g.strokeRect(r.x - .5, r.y - .5, r.w + 1, r.h + 1);
  g.strokeStyle = C.accent; g.lineWidth = live ? 3 : w; g.strokeRect(r.x - .5, r.y - .5, r.w + 1, r.h + 1);
  const masking = t >= 27 && t < 29;
  if (picked && !live && !masking) {
    const u = snap(t, t < 30 ? 6.15 : 36.6, .15);
    for (const [a, b] of [[0, 0], [.5, 0], [1, 0], [1, .5], [1, 1], [.5, 1], [0, 1], [0, .5]]) {
      g.beginPath(); g.arc(r.x + a * r.w, r.y + b * r.h, 5 * u, 0, 7); g.fillStyle = C.accent; g.fill(); g.strokeStyle = '#fff'; g.lineWidth = 1.6; g.stroke();
    }
  }
  if (!live) {
    const s = `${Math.round(r.w * 2)} × ${Math.round(r.h * 2)}`;
    fill(r.x, r.y - 32, width(s, 14, 600, false) + 18, 25, 'rgba(0,0,0,.82)', 6); text(s, r.x + 9, r.y - 14.5, 14, '#fff', 600, 'left', false);
  }
}
const UI = {};
function toolbar(r, name, open) {
  const im = UI[name], w = im.width / 3, h = im.height / 3, x = r.x + r.w - w, y = r.y + r.h + 10;
  clip(x, y, w, h * open, () => g.drawImage(im, x, y, w, h), 0);
}
const barState = t => t < 13 ? 'idle' : t < 16.5 ? 'copied' : t < 17.5 ? 'rect' : t < 18.5 ? 'arrow' : t < 19.5 ? 'oval' : t < 26 ? 'number' : t < 29 ? 'review' : 'masked';

// —— 指针 ——
const PATH = [[0, 760, 560], [2, 900, 420], [3.75, 900, 420], [4, 170, 210], [4.5, 1380, 280], [5, 1360, 740], [5.5, 880, 440], [7.75, 1020, 530, .75], [8, 1020, 530], [8.5, 880, 468, .5], [9, 880, 468],
  [9.5, 1020, 530, .5], [10.9, LEFT + NUM, 0, .5, 'line'], [14.6, 930, 450, .4], [16.4, LEFT - 14, WIN.N.y + 60, .5], [17, 0, 0, .4, 'title'], [17.55, 0, 0, .3, 'tail'], [18, 0, 0, .4, 'tip'], [18.6, 760, 296, .4], [19, 720, 344, .3],
  [19.9, LEFT + 7, LINE(0), .4], [20.45, LEFT + 7, LINE(1), .3], [20.875, 930, 480, .25], [30, 930, 480], [31.5, 1420, 905, .5], [36.4, 1360, 280, .5], [42.3, 1597, 523, .5]];
function pointer(t) {
  const word = LEFT + NUM + width(NOTE.lines[0], 20), spot = {
    line: [LEFT + NUM, LINE(0)], title: [LEFT + 14 + width(NOTE.title, 30, 700), WIN.N.y + 106], tail: [word + 164, LINE(0) - 74], tip: [word + 14, LINE(0) - 2] };
  let x = PATH[0][1], y = PATH[0][2];
  for (const [at, px, py, d = .22, name] of PATH.slice(1)) { const u = snap(t, at, d), [qx, qy] = name ? spot[name] : [px, py]; x = lerp(x, qx, u); y = lerp(y, qy, u); }
  if (t >= SWEEP[0] - .1 && t < 15) { x = LEFT + NUM + sweep(t); y = LINE(0) + 2; }
  return { x, y };
}
const sweep = t => {                                      // 选到第几个字，边缘对齐到字
  const s = NOTE.lines[0], k = SWEEP.filter(a => t >= a).length, n = Math.round(s.length * k / SWEEP.length);
  return width(s.slice(0, n), 20);
};
function cursor(t, p, z) {
  if (t >= 22 && t < 30.25 || t >= 42.75) return;
  const s = 1.9 / Math.max(1, z * .72), down = t >= 6 && t < 6.12 || t >= 8 && t < 8.5 || t >= 9 && t < 9.5 || t >= 11 && t < 13 || t >= 36.5 && t < 36.62 || t >= 42.5;
  g.save(); g.translate(p.x, p.y); g.scale(s * (down ? .86 : 1), s * (down ? .86 : 1));
  const line = (w, c) => { g.strokeStyle = c; g.lineWidth = w; g.stroke(); };
  if (t >= 10.8 && t < 14 ) { g.beginPath(); g.moveTo(-4, -10); g.lineTo(4, -10); g.moveTo(-4, 10); g.lineTo(4, 10); g.moveTo(0, -10); g.lineTo(0, 10); line(3.6, '#fff'); line(1.6, '#111'); }
  else if (t >= 2 && t < 30 && !(t >= 7.7 && t < 9.6)) { g.beginPath(); g.moveTo(-11, 0); g.lineTo(11, 0); g.moveTo(0, -11); g.lineTo(0, 11); line(4, '#fff'); line(1.6, '#111'); }
  else { g.beginPath(); g.moveTo(0, 0); g.lineTo(0, 17); g.lineTo(4, 13.4); g.lineTo(6.8, 19.6); g.lineTo(9.4, 18.4); g.lineTo(6.7, 12.4); g.lineTo(12, 12); g.closePath(); g.lineJoin = 'round'; line(2.6, '#fff'); g.fillStyle = '#111'; g.fill(); }
  g.restore();
}

// —— 镜头：[落定时刻, 用时, x, y, 缩放, 旋转] ——
const NX = 640, STRIP = { x: VIEW.x + VIEW.w / 2, y: VIEW.y + VIEW.h - PAGE / 2 };
// 少推拉：第 2–4 步同一个景别，只有看隐私那一下推近。主角窗口要整个留在画面里，白色窗口被画面边缘切开，短片的轮廓就断了。
const CAM = [[0, 1, 775, 478, .88, 0], [6.5, .5, NX, 366, 1.62, 0],
  [22, .25, 590, 402, 4.3, 0], [27, .12, 600, 392, 2.9, 0], [27.5, .12, NX, 366, 1.62, 0], [31, .5, 1360, 745, 1.56, 0], [36, .4, 1360, 306, 1.56, 0], [44, 1.5, STRIP.x, STRIP.y, 1764 / PAGE, -Math.PI / 2],
  [55.9, .01, 775, 478, .88, 0]];
function camera(t) {
  let v = CAM[0].slice(2, 6);
  for (const [at, d, x, y, z, r, even] of CAM.slice(1)) {
    const u = even ? seg(t, at - d, at) : snap(t, at, d);
    v = [lerp(v[0], x, u), lerp(v[1], y, u), v[2] * (z / v[2]) ** u, lerp(v[3], r, u)];
  }
  return v;
}
/// 下方字幕区一直在，画面区域从头到尾一样大；只有满屏红那一幕例外。
const strip = (t, dark = 0) => {
  const y = H - BAND; fill(0, y, W, BAND, C.band); if (dark > 0) fill(0, y, W, BAND, `rgba(20,10,14,${.9 * dark})`);
  fill(0, y - 1, W, 5, dark > .5 ? '#5a444d' : C.rule); fill(0, y - 1, W * t / DUR, 5, C.accent);
};

// —— 键帽 ——
function caps(keys, x, y, s, press, on = 1, align = 'right') {
  const gap = s * .16, total = keys.length * s + (keys.length - 1) * gap;
  let left = align === 'right' ? x - total : x - total / 2;
  keys.forEach((k, i) => {
    const v = typeof on === 'number' ? on : on[i]; const kx = left + i * (s + gap); if (v <= 0) return;
    clip(kx - 2, y - s * .06, s + 4, s * 1.2, () => {
      const dy = (1 - v) * s * 1.2, sink = press * s * .085, r = s * .17;
      fill(kx, y + s * .085 + dy, s, s, press ? '#a81a3e' : C.grey, r);
      fill(kx, y + sink + dy, s, s, press ? C.accent : C.paper, r); if (!press) stroke(kx + 1, y + 1 + dy, s - 2, s - 2, C.rule, Math.max(1.5, s * .012), r);
      text(k, kx + s / 2, y + sink + dy + s * .5 + s * .165, s * .46, press ? '#fff' : C.ink, 600, 'center', false);
    });
  });
}

// —— 字幕 ——
let night = false;                                        // 字幕区正压暗着，字用白的
function caption(c, t) {
  const light = c.big || night, color = light ? '#fff' : C.ink, x = c.n ? 196 : 96, y = H - BAND + 98, out = 1 - go(t, c.t1 - .18, .18);
  if (c.n) clip(96, y - 62, 80, 82, () => text(String(c.n), 94, y + 70 * (1 - (CAPS.find(o => o.n === c.n) === c ? go(t, c.t0, .25) : 1)) - 80 * (CAPS.findLast(o => o.n === c.n) === c ? 1 - out : 0), 64, light ? '#fff' : C.accent, 700, 'left', false));
  if (c.big) {
    const rows = [['Every capture', 0], ['stays on this Mac.', .125]];
    rows.forEach(([s, d], i) => clip(250, 362 + i * 142, 1500, 146, () => text(s, 262, 362 + i * 142 + 112 + 150 * (1 - go(t, c.t0 + d, .3)) - 150 * (1 - out), 128, '#fff', 700, 'left', false)));
    clip(250, 666, 1500, 100, () => text(c.zh, 266, 738 + 100 * (1 - go(t, c.t0 + .3, .3)) - 100 * (1 - out), 62, '#fff', 500, 'left', true));
    return;
  }
  let px = x;
  clip(x - 6, y - 62, W - x, 82, () => c.en.split(' ').forEach((w, i) => {
    text(w, px, y + 84 * (1 - go(t, c.t0 + i * .03, .25)) - 84 * (1 - out), 60, color, 700, 'left', false); px += width(w + ' ', 60, 700, false);
  }));
  clip(x - 6, y + 22, W - x, 62, () => text(c.zh, x + 1, y + 70 + 64 * (1 - go(t, c.t0 + .15, .25)) - 64 * (1 - out), 40, color, 500, 'left', true));
}
// 主题名是一眼认个大概的标签，设置页的卡片上也有，不按正文计时。
const names = t => t < 2.5 ? [{ id: 'title', text: 'CaptureAnything', x0: 90, y0: 890, x1: 990, y1: 1030, pass: true }] : t < THEME || t >= SKINS[4] ? [] : [LOOKS[skinAt(t)]].map(o => ({ id: 'skin-' + o.key, text: `${o.en.join(' ')} ${o.zh}`, x0: 80, y0: 150, x1: 730, y1: 540, pass: true }));
window.TEXTS = t => names(t).concat(CAPS.filter(c => t >= c.t0 && t < c.t1).flatMap(c => [
  { id: 'en' + c.t0, text: c.en, x0: 96, y0: 840, x1: 190 + width(c.en, 60, 700, false), y1: 960 }, { id: 'zh' + c.t0, text: c.zh, x0: 196, y0: 960, x1: 196 + width(c.zh, 40, 500, true), y1: 1040 }]));

/// 取景框图标：四个圆角加左上角一点，和菜单栏图标同一个形状。
function viewfinder(x, y, w, h, arm, line, color, u = 1) {
  g.strokeStyle = color; g.lineWidth = line; g.lineCap = 'round'; const r = arm * .55, a = arm * u;
  for (const [cx, cy, dx, dy] of [[x, y, 1, 1], [x + w, y, -1, 1], [x, y + h, 1, -1], [x + w, y + h, -1, -1]]) { g.beginPath(); g.moveTo(cx, cy + dy * a); g.arcTo(cx, cy, cx + dx * a, cy, Math.min(r, a)); g.lineTo(cx + dx * a, cy); g.stroke(); }
}

// —— 三格 ——
function cells(t) {
  const h = H - BAND, w = W / 3;
  CELLS.forEach((at, i) => {
    const u = snap(t, at, .22); if (!u) return;
    const x = i * w, c = Math.max(0, t - at);
    clip(x, h * (1 - u), w, h * u, () => {
      fill(x, 0, w, h, i === 1 ? '#fbe6ee' : C.soft);
      const a = { x: x + 70, y: 96, w: 500, h: 340 };
      if (i === 0) {                                       // 录屏
        fill(a.x, a.y, a.w, a.h, C.paper);
        clip(a.x, a.y, a.w, a.h, () => { for (let k = 0; k < 5; k++) { const v = 60 + 180 * Math.abs(Math.sin(c * 1.6 + k * .8)); fill(a.x + 50 + k * 84, a.y + a.h - v - 30, 60, v, k === 2 ? C.ink : C.grey); } });
        stroke(a.x - 4, a.y - 4, a.w + 8, a.h + 8, C.accent, 6);
        const s = `● 00:0${Math.min(9, Math.floor(c) + 1)}`; fill(a.x + a.w / 2 - 105, a.y + a.h + 26, 210, 56, C.bar, 13); text(s, a.x + a.w / 2, a.y + a.h + 63, 26, '#fff', 600, 'center', false);
      } else if (i === 1) {                                // 钉住：下面的东西在走，它不动
        clip(a.x, a.y, a.w, a.h, () => { fill(a.x, a.y, a.w, a.h, C.paper); const o = c * 130; for (let k = 0; k < 22; k++) { const yy = a.y + 30 + k * 46 - o % 368; fill(a.x + 34, yy, 210 + (k * 97) % 8 * 28, 16, k % 8 === 2 ? C.quiet : C.grey); } });
        stroke(a.x, a.y, a.w, a.h, C.rule, 1.5);
        const s = snap(t, at + .5, .2), r = { x: a.x + 190, y: a.y + 110, w: 370, h: 220 }; clip(r.x - 6, r.y - 6, (r.w + 12) * s, r.h + 12, () => { shot(r); stroke(r.x, r.y, r.w, r.h, C.accent, 6); });
      } else {                                             // 取字：图里的字变成能改的字
        fill(a.x, a.y, a.w, a.h, C.paper); stroke(a.x, a.y, a.w, a.h, C.rule, 1.5);
        const rows = L(['周五之前把报价单', '发给王女士', '新版页面的反馈不错'], ['Send the quote', 'to Ms. Wang', 'by Friday']), total = rows.join('').length;
        const n = Math.floor(clamp((c - .5) / 1.5) * total); let left = n;
        rows.forEach((s, k) => { const take = clamp(left, 0, s.length); left -= take; const y = a.y + 104 + k * 84, w0 = width(s, 44, 700);
          fill(a.x + 40, y - 40, w0, 52, C.soft); fill(a.x + 40, y - 40, width(s.slice(0, take), 44, 700), 52, C.paper); clip(a.x + 40, y - 50, width(s.slice(0, take), 44, 700), 74, () => text(s, a.x + 40, y, 44, C.ink, 700));
          if (take > 0 && (take < s.length || k === rows.length - 1) && Math.floor(t * 4) % 2 === 0) fill(a.x + 44 + width(s.slice(0, take), 44, 700), y - 40, 4, 52, C.accent); });
      }
      const name = [['Record', '录屏', 'R'], ['Pin', '钉住', 'P'], ['Text', '取字', 'O']][i], by = 640;
      text(name[0], x + 68, by, 76, C.ink, 700, 'left', false); text(name[1], x + 70, by + 66, 44, C.ink, 500, 'left', true);
      caps([name[2]], x + w - 70, by - 62, 108, t >= at && t < at + .35 ? 1 : 0);
    });
  });
}

// —— 换主题色：真实的设置页，点哪款，整张画面就换成哪款 ——
const SET = { x: 752, y: 52, s: 1.216 };                  // 设置窗口 896 × 610 点，左上角和放大倍数
const spot = (x, y) => ({ x: SET.x + x * SET.s, y: SET.y + y * SET.s });
const CARD = k => spot(304 + (k % 4) * 162, 188), DOT = j => j < 6 ? spot(320 + j * 50, 338) : spot(260, 338);
const skinAt = t => SKINS.findLastIndex(a => t >= a);
function hand(t) {                                        // 指针：提前半拍出发，落在拍子上
  let p = { x: 1500, y: 900 };
  const to = (q, at, d) => { const u = snap(t, at, d); p = { x: lerp(p.x, q.x, u), y: lerp(p.y, q.y, u) }; };
  to({ x: CARD(0).x + 20, y: CARD(0).y + 90 }, 52.75, .4);
  for (const k of [1, 2, 3, 4]) to(CARD(k), SKINS[k] - .08, .4);
  TINTS.forEach((at, j) => to(DOT(j), at - .06, .3));
  return p;
}
function look(t, k) {                                     // 第 k 款皮肤下的整张画面
  wear(k); night = false;
  const at = SKINS[k], h = H - BAND, last = k === 4;
  fill(0, 0, W, H, C.soft);
  if (!last) {                                             // 名字和它的五个颜色
    const o = LOOKS[k];
    o.en.forEach((s, i) => clip(80, 150 + i * 132, 650, 160, () => text(s, 90, 150 + i * 132 + 116 + 160 * (1 - go(t, at + i * .0625, .3)), 136, C.accent, 700, 'left', false)));
    clip(80, 440, 650, 100, () => text(o.zh, 96, 514 + 100 * (1 - go(t, at + .125, .3)), 68, C.ink, 500, 'left', true));
    [C.accent, C.soft, C.tint, C.page, C.ink].forEach((c, i) => {
      const u = go(t, at + .125 + i * .0625, .25), y = 612 + 92 * (1 - u); if (u > 0) { fill(96 + i * 100, y, 84, 92 * u, c); stroke(96 + i * 100, y, 84, 92 * u, C.grey, 2); }
    });
  } else {                                                 // 一张截图：每换一种颜色，旧的框往外退一格
    const n = TINTS.filter(a => t >= a).length, r = { x: 196, y: 278, w: 424, h: 252 }, u = go(t, at, .3);
    const step = n && n < 7 ? go(t, TINTS[n - 1], .16) : 1, colors = [C.accent, ...PRESETS];
    clip(60, 100, 680, 640 * u, () => {
      shot(r);
      const ring = (d, c) => { g.strokeStyle = c; g.lineWidth = 9; g.strokeRect(r.x - d, r.y - d, r.w + 2 * d, r.h + 2 * d); };
      if (n < 7) for (let j = 0; j < n; j++) ring(4 + 17 * (n - 1 - j + step), colors[j]);
      const c = n < 7 ? colors[n] : C.accent; ring(4, c);
      for (const [a, b] of [[0, 0], [.5, 0], [1, 0], [1, .5], [1, 1], [.5, 1], [0, 1], [0, .5]]) { g.beginPath(); g.arc(r.x + a * r.w, r.y + b * r.h, 11, 0, 7); g.fillStyle = c; g.fill(); g.strokeStyle = '#fff'; g.lineWidth = 3; g.stroke(); }
    });
  }
  const w = 896 * SET.s, hh = 610 * SET.s, tinted = TINTS.filter(a => t >= a).length;
  clip(SET.x, SET.y, w, hh, () => {
    g.imageSmoothingQuality = 'high';
    g.drawImage(UI['skin-' + LOOKS[k % 4].key], SET.x, SET.y, w, hh);
    if (last && tinted && tinted < 7) { const q = spot(226, 310); g.drawImage(UI['frame-' + (tinted - 1)], q.x, q.y, 642 * SET.s, 74 * SET.s); }
    for (let i = 0; i < 3; i++) { g.fillStyle = C.grey; g.beginPath(); g.arc(SET.x + 26 + i * 25, SET.y + 25, 7.5, 0, 7); g.fill(); }
  }, 14);
  stroke(SET.x, SET.y, w, hh, k === 2 ? '#71717a' : C.rule, 2, 14);
  strip(t);
  CAPS.filter(c => t >= c.t0 && t < c.t1).forEach(c => caption(c, t));
  const v = snap(t, THEME + .75, .25), y = h + 112 + 90 * (1 - v);
  if (v) clip(W - 716, h + 60, 620, 110, () => { text('in Settings', W - 96, y - 4, 30, C.ink, 600, 'right', false); text('在「设置」里', W - 96, y + 38, 26, C.ink, 500, 'right', true); });
}
function themes(t) {
  const k = skinAt(t), at = SKINS[k], u = k ? 1 - (1 - seg(t, at, at + .45)) ** 3 : 1;   // 起步就快，颜色和重拍同时到
  if (u < 1) {                                             // 新的一款从点下去的地方铺开
    look(t, k - 1);
    const c = CARD(k); g.save(); g.beginPath(); g.arc(c.x, c.y, 1750 * u, 0, 7); g.clip(); look(t, k); g.restore();
  } else look(t, k);
  wear(0);
  const p = hand(t), down = [...SKINS.slice(1), ...TINTS].some(a => t >= a - .04 && t < a + .1), s = 2.5 * (down ? .84 : 1);
  g.save(); g.translate(p.x, p.y); g.scale(s, s); g.beginPath(); g.moveTo(0, 0); g.lineTo(0, 17); g.lineTo(4, 13.4); g.lineTo(6.8, 19.6); g.lineTo(9.4, 18.4); g.lineTo(6.7, 12.4); g.lineTo(12, 12); g.closePath();
  g.lineJoin = 'round'; g.strokeStyle = '#fff'; g.lineWidth = 2.6; g.stroke(); g.fillStyle = '#111'; g.fill(); g.restore();
}

// —— 主循环 ——
function draw(now) {                                      // now 是片子里的时刻；t 去掉了换肤那一段
  if (now >= THEME && now < THEME + LATE) return themes(now);
  const t = now < THEME ? now : now - LATE;
  if (t >= 52 && t < 56) {
    fill(0, 0, W, H, C.accent);
    const u = snap(t, 53, .25); if (u) { viewfinder(150, 250, W - 300, 580, 150, 20, '#fff', u); if (t >= 53) { g.fillStyle = '#fff'; g.beginPath(); g.arc(96, 196, 24, 0, 7); g.fill(); } }
    CAPS.filter(c => c.big && now >= c.t0 && now < c.t1).forEach(c => caption(c, now));
    return;
  }
  const [cx, cy, z, rot] = camera(t), my = (H - BAND) / 2, r = selection(t), p = pointer(t);
  fill(0, 0, W, H, C.soft);
  g.save(); g.translate(W / 2, my); g.rotate(rot); g.scale(z, z); g.translate(-cx, -cy);
  const joined = t >= 42.5 && t < 56;
  if (!joined || t < 43) desk(t);
  if (t >= 30 && t < 43) {                                 // 贴图和长图两步，不相干的窗口退进背景
    const u = go(t, 30, .4), k = go(t, 35.6, .4);
    for (const [name, v] of [['D', u], ['P', u], ['N', u], ['E', u], ['B', u * (1 - k)], ['C', k]]) if (v > 0) {
      const w = WIN[name]; g.save(); g.globalAlpha = .88 * v; fill(w.x - 2, w.y - 2, w.w + 4, w.h + 4, C.soft, 10); g.restore();
    }
  }
  const dark = shade(t);
  if (dark) {
    g.fillStyle = `rgba(0,0,0,${dark})`; g.beginPath(); g.rect(-2000, -2000, 6000, 6000); if (r) g.rect(r.x, r.y, r.w, r.h); g.fill('evenodd');
  }
  // 划字的选区
  if (t >= SWEEP[0] && t < 16) fill(LEFT + NUM, LINE(0) - 14, sweep(t), 29, C.blue);
  // 特写时只留电话和邮箱
  const close = snap(t, 22, .25) * (1 - go(t, 27.38, .12));
  if (close > 0) {
    g.fillStyle = `rgba(20,10,14,${.9 * close})`; g.beginPath(); g.rect(-2000, -2000, 6000, 6000);
    for (const i of [0, 1]) { const c = cover(i); g.rect(c.x - 8, c.y - 5, c.w + 16, c.h + 10); } g.fill('evenodd');
    if (t >= 26 && t < 27.5) { const y = lerp(LINE(2) - 60, LINE(3) + 60, seg(t, 26, 27)); if (t < 27) fill(-2000, y, 6000, 1.6, C.accent); }
    drawCovers(t);
  }
  if (r && close === 0) lasso(r, t, z);
  if (t >= 6 && t < 30 && !(close > .01)) toolbar(r, barState(t), snap(t, 6.4, .2));
  if (t >= 36.5 && t < 37) toolbar(VIEW, 'idle', snap(t, 36.7, .15));
  if (t >= 37 && t < 42.62) {                              // 长图控制条
    const im = UI.hud, w = im.width / 3, h = im.height / 3, x = VIEW.x + VIEW.w / 2 - w / 2 + 0, y = VIEW.y + VIEW.h + 12, px = Math.round((416 + scrolled(t)) * 2);
    g.drawImage(im, x, y, w, h); text(px === 832 ? L('向下滚动，或点「自动滚动」', 'Scroll down, or click Auto scroll') : L(`已拼接 ${px} px · 继续向下`, `Stitched ${px} px · Keep going`), x + 15, y + 28, 13.5, '#fff', 500);
    if (t >= 42.5) fill(x + 500, y + 7, 74, 32, 'rgba(255,255,255,.35)', 7);
  }
  if (joined) {                                            // 框撑开，露出接好的一整张
    const u = go(t, 42.5, .9), top = VIEW.y + VIEW.h - PAGE, f = mix(VIEW, { x: VIEW.x, y: top, w: VIEW.w, h: PAGE }, u);
    const veil = go(t, 42.5, .45); g.save(); g.globalAlpha = 1; const e = 3000 * veil; fill(f.x - e, f.y - e, f.w + 2 * e, f.h + 2 * e, C.soft); g.restore();
    clip(f.x, f.y, f.w, f.h, () => page(VIEW.x, top));
    g.strokeStyle = C.accent; g.lineWidth = 6 / z; g.strokeRect(f.x, f.y, f.w, f.h);
  }
  if (r || t < 4 || t >= 30) cursor(t, p, z);
  g.restore();

  if (joined && t >= 44) {                                  // 尺寸线
    const u = snap(t, 44.5, .25), x0 = W / 2 - 882, y0 = my + VIEW.w / 2 * z + 44;
    fill(x0, y0, 1764 * u, 3, C.ink); fill(x0, y0 - 12, 3, 27, C.ink); if (u === 1) fill(x0 + 1761, y0 - 12, 3, 27, C.ink);
    if (t >= 44.5) text(`${VIEW.w * 2} × ${PAGE * 2} px`, x0, y0 + 56, 34, C.ink, 700, 'left', false);
  }
  if (t >= CELLS[0] - .25 && t < 52) cells(t);

  // 复制到的文字、图片停在右下角的「剪贴板」
  strip(now, close); night = close > .5;
  if (now < 2.5) {                                         // 开场先报名字
    const out = go(now, 2.25, .2), y = H - BAND + 134; clip(90, H - BAND + 40, 900, 140, () => { viewfinder(112, y - 48 - 150 * out, 56, 56, 17, 7, C.accent); g.fillStyle = C.accent; g.beginPath(); g.arc(101, y - 59 - 150 * out, 7, 0, 7); g.fill(); text('CaptureAnything', 200, y - 150 * out, 68, C.ink, 700, 'left', false); });
  }
  if (t >= 13 && t < 16) {
    const u = go(t, 13, .4), v = 1 - go(t, 15.75, .2), s = NOTE.lines[0], wide = Math.max(width(s, 26, 600), 300) + 56, x = W - 96 - wide, y = H - BAND + 42;
    const a = { x: W / 2 + (LEFT + NUM - cx) * z, y: my + (LINE(0) - 14 - cy) * z }, q = { x: lerp(a.x, x, u), y: lerp(a.y, y, u) };
    if (v > 0) clip(q.x - 3, q.y - 3, (wide + 6) * v, 126, () => { fill(q.x, q.y, wide, 116, C.paper); stroke(q.x, q.y, wide, 116, C.rule, 2); text(L('剪贴板', 'Clipboard'), q.x + 28, q.y + 40, 20, C.quiet, 500); text(s, q.x + 28, q.y + 82, 26, C.ink, 600); });
  }
  if (t >= 30 && t < 32.25) {
    const u = go(t, 30, .5), to = { x: W - 96 - 250, y: H - BAND + 40, w: 250, h: 148 }, a = { x: W / 2 + (WIN.N.x - 640) * 1.62, y: my + (WIN.N.y - 366) * 1.62, w: WIN.N.w * 1.62, h: WIN.N.h * 1.62 };
    const back = go(t, 32, .25), c = { x: W / 2 + (BUBBLE.x - cx) * z, y: my + (BUBBLE.y - cy) * z, w: BUBBLE.w * z, h: BUBBLE.h * z }, q = mix(mix(a, { ...to, x: t < 31 ? to.x : lerp(to.x, to.x - 280, snap(t, 31.25, .2)) }, u), c, back);
    shot(q);
  }
  for (const [t0, t1, keys, ...press] of KEYS) if (t >= t0 && t < t1) caps(keys, W - 96, H - BAND + 52, 112, press.some(a => t >= a && t < a + .22) ? 1 : 0, go(t, t0, .16) * (1 - go(t, t1 - .1, .1)));
  CAPS.filter(c => !c.big && now >= c.t0 && now < c.t1).forEach(c => caption(c, now));

  const rise = snap(now, THEME, .25); if (now < THEME && rise) clip(0, (H - BAND) * (1 - rise), W, (H - BAND) * rise, () => look(now, 0));   // 换肤那一段推上来

  // 开场和片尾的三个大键帽
  const big = (inAt, down, out) => {
    const on = [0, .25, .5].map(d => snap(t, inAt + d, .18)), gone = go(t, out, .25), s = 300, y = (H - BAND) / 2 - s / 2;
    if (gone < 1) caps(['⌥', '⌘', 'A'], W / 2, y - gone * 900, s, t >= down ? 1 : 0, on, 'center');
  };
  if (t < 4) big(1, 2, 3.75);
  if (t >= 56) {
    big(56, 58.5, 99);
    const u = snap(t, 57.25, .25), x = W - 96; if (u) clip(x - 620, H - BAND + 60, 620, 110, () => {
      const s = 30, y = H - BAND + 112 + 90 * (1 - u); viewfinder(x - 40, y - 24, 32, 32, 10, 4, C.ink); g.fillStyle = C.ink; g.beginPath(); g.arc(x - 46, y - 30, 4, 0, 7); g.fill();
      text('or click the menu bar icon', x - 70, y - 4, s, C.ink, 600, 'right', false); text('也可以点菜单栏图标', x - 70, y + 38, 26, C.ink, 500, 'right', true); });
  }
}

window.DUR = DUR; window.EV = EV;
window.render = t => { g.setTransform(1, 0, 0, 1, 0, 0); g.globalAlpha = 1; draw(t); };
const load = name => new Promise((ok, no) => { const im = new Image(); im.onload = () => { UI[name] = im; ok(); }; im.onerror = no; im.src = `ui/${ZH ? 'zh' : 'en'}-${name}.png`; });
await Promise.all(['idle', 'copied', 'rect', 'arrow', 'oval', 'number', 'review', 'masked', 'hud', ...LOOKS.map(o => 'skin-' + o.key), ...PRESETS.map((_, i) => 'frame-' + i)].map(load));
const probe = NOTE.title + NOTE.lines.join('') + CAPS.map(c => c.zh).join('') + LOOKS.map(o => o.zh).join('');
await Promise.all([500, 600, 700, 800].flatMap(w => [document.fonts.load(`${w} 40px Inter`, 'Aa⌥⌘↩'), document.fonts.load(`${w} 40px Noto`, probe)]));
window.READY = true;
