// 首屏演示：同一页放在两块屏上，写在哪边另一边都跟着出现。
// 笔迹的数据和画法与 App 一致：坐标按页面归一化，笔宽公式同 server/web/src/lib/inkmath.ts。

const PENS = {
  blue: { type: "ballpoint", width: 8, color: "rgba(24,90,210,.95)" },
  red: { type: "fountain", width: 9, color: "rgba(220,40,40,.95)" },
  marker: { type: "marker", width: 22, color: "rgba(255,214,40,.4)" },
};
const FIT_WIDTH = 800; // 笔宽的单位：页面按 800 点宽摆放
const ASPECT = 680 / 480;

const strokeWidth = (type, p, w) =>
  type === "fountain" ? 0.3 + Math.pow(p, 1.6) * w * 1.3 : type === "marker" ? w : 0.6 + p * w;

function fountainTaper(type, i, n) {
  if (type !== "fountain" || n <= 2) return 1;
  const t = i / (n - 1), a = Math.min(t, 1 - t) / 0.16;
  return a >= 1 ? 1 : a * a * (3 - 2 * a) * 0.82 + 0.18;
}

/** 两端半圆的一段；各段放进同一条路径一次填充，半透明的笔接缝处不会叠深。 */
function capsule(path, x0, y0, x1, y1, r) {
  const a = Math.atan2(y1 - y0, x1 - x0);
  path.moveTo(x0 + r * Math.cos(a + Math.PI / 2), y0 + r * Math.sin(a + Math.PI / 2));
  path.arc(x0, y0, r, a + Math.PI / 2, a - Math.PI / 2);
  path.arc(x1, y1, r, a - Math.PI / 2, a + Math.PI / 2);
  path.closePath();
}

function drawStroke(ctx, stroke) {
  const { type, width, color } = PENS[stroke.pen];
  const pts = stroke.pts, n = pts.length, fh = FIT_WIDTH * ASPECT;
  if (!n) return;
  const X = (i) => pts[i][0] * FIT_WIDTH, Y = (i) => pts[i][1] * fh;
  if (n === 1) {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(X(0), Y(0), strokeWidth(type, pts[0][2], width) / 2, 0, Math.PI * 2);
    ctx.fill();
    return;
  }
  if (type === "marker") {
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.lineCap = "square";
    ctx.lineJoin = "round";
    ctx.beginPath();
    ctx.moveTo(X(0), Y(0));
    for (let i = 1; i < n; i++) ctx.quadraticCurveTo(X(i - 1), Y(i - 1), (X(i - 1) + X(i)) / 2, (Y(i - 1) + Y(i)) / 2);
    ctx.lineTo(X(n - 1), Y(n - 1));
    ctx.stroke();
    return;
  }
  const path = new Path2D();
  let px = X(0), py = Y(0);
  for (let i = 1; i <= n; i++) {
    const last = i === n, k = Math.min(i, n - 1);
    const cx = X(i - 1), cy = Y(i - 1);
    const ex = last ? cx : (cx + X(i)) / 2, ey = last ? cy : (cy + Y(i)) / 2;
    const r = Math.max(0.35, strokeWidth(type, pts[k][2], width) * fountainTaper(type, k, n) / 2);
    const steps = last ? 1 : 4;
    let qx = px, qy = py;
    for (let s = 1; s <= steps; s++) {
      const t = s / steps, u = 1 - t;
      const x = u * u * px + 2 * u * t * cx + t * t * ex, y = u * u * py + 2 * u * t * cy + t * t * ey;
      capsule(path, qx, qy, x, y, r);
      qx = x; qy = y;
    }
    px = ex; py = ey;
  }
  ctx.fillStyle = color;
  ctx.fill(path, "nonzero");
}

// ── 两块屏 ────────────────────────────────────────────────

const demo = document.querySelector("[data-demo]");
const strokes = [];
let live = null;
let pen = "blue";

const views = [...demo.querySelectorAll("[data-view]")].map((el) => ({
  el,
  page: el.querySelector(".page"),
  ink: el.querySelector(".ink"),
  wet: el.querySelector(".wet"),
  tip: el.querySelector(".tip"),
  follows: el.dataset.view === "mac",
  y: 0,
  target: 0,
}));

function context(canvas) {
  const ctx = canvas.getContext("2d");
  const k = canvas.width / FIT_WIDTH;
  ctx.setTransform(k, 0, 0, k, 0, 0);
  return ctx;
}
function wipe(canvas) {
  const ctx = canvas.getContext("2d");
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, canvas.width, canvas.height);
}
function redraw(view) {
  wipe(view.ink);
  const ctx = context(view.ink);
  for (const s of strokes) drawStroke(ctx, s);
}
function resize() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
  for (const v of views) {
    const w = Math.round(v.page.clientWidth * dpr), h = Math.round(v.page.clientWidth * ASPECT * dpr);
    if (!w || (v.ink.width === w && v.ink.height === h)) continue;
    for (const c of [v.ink, v.wet]) { c.width = w; c.height = h; }
    redraw(v);
  }
}

const undo = demo.querySelector("[data-undo]");
const clear = demo.querySelector("[data-clear]");
const updateButtons = () => { undo.disabled = clear.disabled = strokes.length === 0; };

// ── 每帧：画正在写的一笔，Mac 那边平缓跟到笔尖所在的位置 ──────────

let frame = 0;
let lastTime = 0;
const wake = () => { if (!frame) { lastTime = 0; frame = requestAnimationFrame(tick); } };
const calm = matchMedia("(prefers-reduced-motion: reduce)");

function tick(now) {
  frame = 0;
  const dt = lastTime ? Math.min(0.05, (now - lastTime) / 1000) : 1 / 60;
  lastTime = now;
  let moving = false;
  for (const v of views) {
    wipe(v.wet);
    if (live) drawStroke(context(v.wet), live);
    const p = live && live.pts[live.pts.length - 1];
    const showTip = p && live.from !== v;
    v.tip.hidden = !showTip;
    if (showTip) {
      v.tip.style.left = `${p[0] * 100}%`;
      v.tip.style.top = `${p[1] * 100}%`;
    }
    if (v.follows) {
      if (showTip) {
        const pageH = v.page.clientWidth * ASPECT, viewH = v.el.clientHeight;
        const y = p[1] * pageH, top = v.target;
        // 笔尖快出可见范围才跟，免得每写一笔页面都在动
        if (y < top + viewH * 0.18 || y > top + viewH * 0.82) {
          v.target = Math.max(0, Math.min(pageH - viewH, y - viewH * 0.5));
        }
      }
      const gap = v.target - v.y;
      if (Math.abs(gap) > 0.3) {
        v.y += calm.matches ? gap : gap * (1 - Math.exp(-dt * 7));
        moving = true;
      } else v.y = v.target;
      v.page.style.transform = `translateY(${-v.y}px)`;
    }
  }
  updateButtons();
  if (moving || live) frame = requestAnimationFrame(tick);
}

function commit() {
  if (!live) return;
  const s = live;
  live = null;
  strokes.push(s);
  for (const v of views) drawStroke(context(v.ink), s);
  wake();
}

// ── 写字 ──────────────────────────────────────────────────

for (const v of views) {
  let id = null, last = null;
  const point = (e) => {
    const r = v.page.getBoundingClientRect();
    return [(e.clientX - r.left) / r.width, (e.clientY - r.top) / (r.width * ASPECT)];
  };
  /** 有压感用压感；鼠标和手指没有，按快慢估：写得越快越细。 */
  const pressure = (e, x, y) => {
    if (e.pointerType === "pen" && e.pressure > 0) return e.pressure;
    if (!last) return 0.45;
    const speed = Math.hypot(x - last.x, (y - last.y) * ASPECT) / Math.max(1, e.timeStamp - last.t);
    return last.p + (Math.max(0.28, 0.62 - speed * 160) - last.p) * 0.25;
  };
  const add = (e) => {
    const [x, y] = point(e);
    if (last && Math.hypot(x - last.x, y - last.y) < 0.0008) return;
    const p = pressure(e, x, y);
    live.pts.push([x, y, p]);
    last = { x, y, p, t: e.timeStamp };
  };
  v.page.addEventListener("pointerdown", (e) => {
    if (id !== null || e.button !== 0) return;
    if (v.follows && e.pointerType === "touch") return; // 触屏上 Mac 那块留给页面滚动
    e.preventDefault();
    stopIntro();
    id = e.pointerId;
    v.page.setPointerCapture(id);
    last = null;
    live = { pen, pts: [], from: v };
    add(e);
    wake();
  });
  v.page.addEventListener("pointermove", (e) => {
    if (e.pointerId !== id || !live) return;
    const list = e.getCoalescedEvents?.() ?? [];
    for (const c of list.length ? list : [e]) add(c);
  });
  const end = (e) => {
    if (e.pointerId !== id) return;
    id = null;
    commit();
  };
  v.page.addEventListener("pointerup", end);
  v.page.addEventListener("pointercancel", end);
}

for (const b of demo.querySelectorAll("[data-pen]")) {
  b.addEventListener("click", () => {
    pen = b.dataset.pen;
    for (const o of demo.querySelectorAll("[data-pen]")) o.setAttribute("aria-pressed", String(o === b));
  });
}
undo.addEventListener("click", () => { stopIntro(); strokes.pop(); views.forEach(redraw); wake(); });
clear.addEventListener("click", () => { stopIntro(); strokes.length = 0; views.forEach(redraw); wake(); });

// ── 开场：在平板上写下 9、16、25（网址带 ?still 时直接画好，检查和截图用） ───────────────────────────────

// 控制点，字高 1.36、字宽约 0.8
const GLYPHS = {
  9: [[[.76, .2], [.52, .02], [.2, .14], [.1, .42], [.3, .62], [.6, .5], [.78, .2], [.78, .22], [.76, .55], [.68, .98], [.52, 1.36]]],
  1: [[[.24, .32], [.5, .02], [.5, .02], [.49, .5], [.4, 1.36]]],
  6: [[[.7, .03], [.42, .3], [.2, .75], [.2, 1.14], [.45, 1.36], [.74, 1.16], [.7, .86], [.42, .8], [.2, 1.02]]],
  2: [[[.12, .32], [.3, .05], [.62, .08], [.68, .4], [.42, .85], [.08, 1.3], [.08, 1.3], [.42, 1.24], [.84, 1.31]]],
  5: [[[.3, .1], [.22, .62], [.22, .62], [.5, .53], [.77, .78], [.68, 1.18], [.4, 1.36], [.1, 1.24]], [[.3, .09], [.8, .03]]],
  "+": [[[.05, .78], [.4, .74], [.76, .76]], [[.42, .4], [.41, .76], [.39, 1.14]]],
  "=": [[[.06, .62], [.4, .58], [.78, .6]], [[.08, .96], [.42, .92], [.8, .95]]],
};

/** 过控制点的光滑曲线，取成密点；坐标是演示页图片的像素（1600 宽）。 */
function curve(ctrl, x, y, size, pressureTop = 0.62) {
  const at = (i) => ctrl[Math.max(0, Math.min(ctrl.length - 1, i))];
  const out = [];
  for (let i = 0; i < ctrl.length - 1; i++) {
    const [a, b, c, d] = [at(i - 1), at(i), at(i + 1), at(i + 2)];
    const steps = Math.max(2, Math.round(Math.hypot(c[0] - b[0], c[1] - b[1]) * size / 9));
    for (let s = i ? 1 : 0; s <= steps; s++) {
      const t = s / steps;
      const f = (k) => 0.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3);
      out.push([(x + f(0) * size) / 1600, (y + f(1) * size) / (1600 * ASPECT)]);
    }
  }
  return out.map((p, i) => {
    const t = i / Math.max(1, out.length - 1);
    return [p[0], p[1], 0.3 + (pressureTop - 0.3) * Math.sin(Math.PI * Math.min(1, 0.15 + t * 0.85)) + Math.sin(i * 1.7) * 0.02];
  });
}
const ADVANCE = { 9: 1.16, 1: 0.7, 6: 0.98, 2: 1, 5: 0.95, "+": 0.92, "=": 1.02 };
function write(penName, text, x, y, size) {
  let at = x;
  return [...text].flatMap((ch, i) => {
    const left = at;
    at += ADVANCE[ch] * size;
    return GLYPHS[ch].map((g) => ({ pen: penName, pts: curve(g, left, y + (i % 2) * size * 0.05, size) }));
  });
}
const INTRO = [
  { pen: "marker", pts: curve([[0, 0], [260, 3], [518, -2]], 352, 285, 1) },
  ...write("blue", "9", 545, 545, 58),
  ...write("blue", "16", 890, 452, 60),
  ...write("blue", "25", 772, 1015, 62),
  ...write("red", "9+16=25", 1060, 890, 58),
  { pen: "red", pts: curve([[0, 6], [120, -2], [250, 4], [384, -6]], 1062, 1012, 1, 0.7) },
];

let intro = null;
function stopIntro() {
  if (!intro) return;
  const rest = intro.queue;
  cancelAnimationFrame(intro.raf);
  clearTimeout(intro.timer);
  intro = null;
  if (live) { live.pts = live.full; commit(); }
  for (const s of rest) { strokes.push(s); for (const v of views) drawStroke(context(v.ink), s); }
  wake();
}
function playIntro() {
  const tablet = views.find((v) => !v.follows);
  intro = { queue: INTRO.slice(), raf: 0, timer: 0 };
  if (calm.matches) return stopIntro();
  const next = () => {
    const s = intro.queue.shift();
    if (!s) { intro = null; return; }
    live = { pen: s.pen, pts: [s.pts[0]], full: s.pts, from: tablet };
    wake();
    const start = performance.now(), rate = s.pen === "marker" ? 90 : 105; // 每秒多少个点
    const step = (now) => {
      if (!intro) return;
      const n = Math.min(s.pts.length, 1 + Math.floor((now - start) / 1000 * rate));
      live.pts = s.pts.slice(0, n);
      if (n < s.pts.length) { intro.raf = requestAnimationFrame(step); return; }
      commit();
      intro.timer = setTimeout(next, 130);
    };
    intro.raf = requestAnimationFrame(step);
  };
  intro.timer = setTimeout(next, 500);
}

new ResizeObserver(resize).observe(demo);
resize();
updateButtons();
if (new URLSearchParams(location.search).has("still")) { intro = { queue: INTRO.slice(), raf: 0, timer: 0 }; stopIntro(); }
else playIntro();

// ── 下载按钮：指到最新版的安装包；取不到就保留页面里写好的发布页链接 ────

async function latest(repo, suffix, name) {
  try {
    const res = await fetch(`https://api.github.com/repos/Unireader/${repo}/releases/latest`);
    if (!res.ok) return;
    const release = await res.json();
    const file = release.assets.find((a) => a.name.endsWith(suffix));
    const version = file?.name.match(/\d+\.\d+\.\d+/)?.[0];
    if (!version) return;
    for (const a of document.querySelectorAll(`[data-download="${name}"]`)) a.href = file.browser_download_url;
    for (const el of document.querySelectorAll(`[data-version="${name}"]`)) {
      el.textContent = el.dataset.text.replace("%", version);
      el.hidden = false;
    }
  } catch { /* 离线或接口限流：用页面里的链接 */ }
}
latest("uni-reader", ".dmg", "mac");
latest("uni-reader-android", ".apk", "android");
