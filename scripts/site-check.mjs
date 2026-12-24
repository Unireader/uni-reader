#!/usr/bin/env node
// 项目主页（site/）的检查：起本机静态服务和无界面 Chrome（临时配置目录，不碰正在用的浏览器），真的在演示上写几笔。
// 用法：node scripts/site-check.mjs [截图目录]。GitHub 接口用假数据，不联网。
import { spawn } from "node:child_process";
import { mkdtempSync, mkdirSync, rmSync, readFileSync, writeFileSync, existsSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const SITE = resolve(dirname(fileURLToPath(import.meta.url)), "../site");
const SHOTS = process.argv[2] && resolve(process.argv[2]);
const CHROME = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const TYPES = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".svg": "image/svg+xml", ".webp": "image/webp", ".png": "image/png", ".woff": "font/woff", ".pdf": "application/pdf" };

let failed = 0;
/** 一组检查：几组同时跑，各自攒好结果再一次打印，免得混在一起。 */
async function group(title, run) {
  const lines = [title];
  const check = (ok, what) => { lines.push(`${ok ? "通过" : "失败"}  ${what}`); if (!ok) failed++; };
  try { await run(check); } catch (e) { check(false, `中途出错：${e.stack}`); }
  console.log(lines.join("\n") + "\n");
}

// 和线上一样放在 /uni-reader/ 下，绝对路径写错当场就 404
const missing = [];
const server = createServer((req, res) => {
  const path = decodeURIComponent(new URL(req.url, "http://x").pathname);
  let file = path.startsWith("/uni-reader/") ? join(SITE, path.slice("/uni-reader/".length)) : "";
  if (file && existsSync(file) && statSync(file).isDirectory()) file = join(file, "index.html");
  if (!file || !existsSync(file)) { missing.push(path); res.writeHead(404).end(); return; }
  res.writeHead(200, { "content-type": TYPES[extname(file)] ?? "application/octet-stream" }).end(readFileSync(file));
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const base = `http://127.0.0.1:${server.address().port}/uni-reader/`;

const profile = mkdtempSync(join(tmpdir(), "site-check-"));
const chrome = spawn(CHROME, ["--headless=new", `--user-data-dir=${profile}`, "--remote-debugging-port=0", "--no-first-run", "--disable-background-networking", "--disable-component-update", "--disable-sync", "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows", "--disable-background-timer-throttling", "--hide-scrollbars", "--lang=en-US", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
const wsURL = await new Promise((done, fail) => {
  let text = "";
  chrome.stderr.on("data", (d) => { text += d; const m = text.match(/DevTools listening on (ws:\S+)/); if (m) done(m[1]); });
  chrome.on("exit", () => fail(new Error("Chrome 没起来：" + text)));
});

const ws = new WebSocket(wsURL);
await new Promise((done) => ws.addEventListener("open", done));
let seq = 0;
const waiting = new Map(), listeners = [];
ws.addEventListener("message", (e) => {
  const m = JSON.parse(e.data);
  if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); m.error ? w.fail(new Error(m.error.message)) : w.done(m.result); }
  else for (const l of listeners) l(m);
});
const send = (method, params = {}, sessionId) => new Promise((done, fail) => { waiting.set(++seq, { done, fail }); ws.send(JSON.stringify({ id: seq, method, params, sessionId })); });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function open(path, { width = 1440, height = 900, mobile = false, api = true } = {}) {
  const { targetId } = await send("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
  const call = (method, params) => send(method, params, sessionId);
  const errors = [];
  listeners.push((m) => {
    if (m.sessionId !== sessionId) return;
    if (m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === "Fetch.requestPaused") {
      const { requestId, request } = m.params;
      const android = request.url.includes("android");
      const name = android ? "UniReader-android-9.8.7.apk" : "UniReader-9.8.7.dmg";
      const body = JSON.stringify({ assets: [{ name: "SHA256SUMS.txt", browser_download_url: "x" }, { name, browser_download_url: `https://example.com/${name}` }] });
      call("Fetch.fulfillRequest", { requestId, responseCode: api ? 200 : 403, responseHeaders: [{ name: "access-control-allow-origin", value: "*" }], body: Buffer.from(api ? body : "{}").toString("base64") });
    }
  });
  await call("Runtime.enable");
  await call("Page.enable");
  await call("Fetch.enable", { patterns: [{ urlPattern: "https://api.github.com/*" }] });
  await call("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: mobile ? 2 : 1, mobile });
  if (mobile) await call("Emulation.setTouchEmulationEnabled", { enabled: true });
  await call("Page.navigate", { url: base + path });
  const js = async (expression) => {
    const r = await call("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? expression);
    return r.result.value;
  };
  await sleep(300);
  await js(`new Promise((r) => document.readyState === "complete" ? r() : addEventListener("load", r))`);
  await js("document.fonts.ready.then(() => 0)");
  await sleep(300);
  const shot = async (name, full = false) => {
    if (!SHOTS) return;
    mkdirSync(SHOTS, { recursive: true });
    if (full) await js(`document.querySelectorAll("img").forEach((i) => { i.loading = "eager"; }); Promise.all([...document.images].map((i) => i.decode().catch(() => 0))).then(() => 0)`);
    const h = full ? await js("document.documentElement.scrollHeight") : height;
    const { data } = await call("Page.captureScreenshot", { format: "png", captureBeyondViewport: full, clip: { x: 0, y: 0, width, height: h, scale: 1 } });
    writeFileSync(join(SHOTS, name), Buffer.from(data, "base64"));
  };
  return { call, js, shot, errors, close: () => send("Target.closeTarget", { targetId }) };
}

/** 某块屏的笔迹画布上有颜色的像素占多少（千分比）。 */
const inked = (view) => `(() => { const c = document.querySelector('[data-view="${view}"] .ink'); const d = c.getContext("2d").getImageData(0, 0, c.width, c.height).data; let n = 0; for (let i = 3; i < d.length; i += 4) if (d[i] > 20) n++; return n / (c.width * c.height) * 1000; })()`;
const rect = (sel) => `(() => { const r = document.querySelector('${sel}').getBoundingClientRect(); return { x: r.left, y: r.top, w: r.width, h: r.height }; })()`;

try {
  const pages = [["", "en"], ["zh/", "zh-Hans"]].map(([path, lang]) => group(lang, async (check) => {
    const p = await open(path + "?still");
    check(await p.js("document.documentElement.lang") === lang, "语言对");
    check(await p.js(`document.fonts.check('700 40px "UniReader Heading"')`), "标题字体装上了");
    await p.js(`document.querySelectorAll("img").forEach((i) => { i.loading = "eager"; }); Promise.all([...document.images].map((i) => i.decode().catch(() => 0))).then(() => 0)`);
    check(await p.js(`[...document.images].every((i) => i.naturalWidth > 0 && Math.abs(i.naturalWidth / i.naturalHeight - i.width / i.height) < 0.02)`), "图片都在，比例没变形");
    check(await p.js(`[...document.querySelectorAll('[data-download="mac"]')].every((a) => a.href.endsWith("9.8.7.dmg"))`), "Mac 下载按钮指到最新的 dmg");
    check(await p.js(`document.querySelector('[data-download="android"]').href.endsWith("9.8.7.apk")`), "安卓下载按钮指到最新的 apk");
    check(await p.js(`document.querySelector('[data-version="mac"]').offsetWidth > 0 && document.querySelector('[data-version="mac"]').textContent.includes("9.8.7")`), "显示版本号");
    await p.shot(`${lang}-top.png`);
    await p.shot(`${lang}-full.png`, true);

    await p.js(`document.querySelector("[data-clear]").click()`);
    check(await p.js(inked("tablet")) === 0 && await p.js(inked("mac")) === 0, "清空后两块屏都没有笔迹");
    for (const [from, to] of [["tablet", "mac"], ["mac", "tablet"]]) {
      const r = await p.js(rect(`[data-view="${from}"] .page`));
      const at = (t) => ({ x: r.x + r.w * (0.3 + 0.35 * t), y: r.y + r.w * (0.22 + 0.06 * Math.sin(t * 6)) });
      await p.call("Input.dispatchMouseEvent", { type: "mousePressed", button: "left", buttons: 1, clickCount: 1, ...at(0) });
      for (let i = 1; i <= 24; i++) await p.call("Input.dispatchMouseEvent", { type: "mouseMoved", button: "left", buttons: 1, ...at(i / 24) });
      await p.call("Input.dispatchMouseEvent", { type: "mouseReleased", button: "left", clickCount: 1, ...at(1) });
      await sleep(80);
      const [a, b] = [await p.js(inked(from)), await p.js(inked(to))];
      check(a > 0.5 && Math.abs(a - b) / a < 0.25, `写在 ${from}，${to} 上同时出现（${a.toFixed(2)}‰ / ${b.toFixed(2)}‰）`);
      await p.js(`document.querySelector("[data-undo]").click()`);
      check(await p.js(inked(from)) === 0 && await p.js(inked(to)) === 0, "撤销后两块屏都没有了");
    }
    check(await p.js(`document.querySelector("[data-undo]").disabled`), "没有笔迹时撤销不可用");
    check(p.errors.length === 0, `没有脚本报错${p.errors.join("；")}`);
    await p.close();
  }));

  const sizes = [["", "en"], ["zh/", "zh-Hans"]].map(([path, lang]) => group(`${lang} 各种宽度`, async (check) => {
    for (const [width, height] of [[390, 844], [820, 1180], [1100, 700]]) {
      const m = await open(path + "?still", { width, height, mobile: width < 1000, api: false });
      check(await m.js("document.documentElement.scrollWidth") <= width, `${width} 宽不出横向滚动条`);
      if (width === 390) {
        check(await m.js(`document.querySelector('[data-download="mac"]').href.endsWith("/releases/latest")`), "接口取不到时留着发布页链接");
        await m.shot(`${lang}-phone.png`, true);
      } else await m.shot(`${lang}-${width}.png`);
      await m.close();
    }
  }));

  const intro = group("开场动画", async (check) => {
    const p = await open("");
    let followed = false;
    for (let i = 0; i < 150; i++) {
      if (/translateY\(-[1-9]/.test(await p.js(`document.querySelector('[data-view="mac"] .page').style.transform`))) followed = true;
      if (i === 40) await p.shot("intro.png");
      await sleep(100);
      const a = await p.js(inked("tablet"));
      if (i > 100 && a > 5) break;
    }
    check(followed, "Mac 那边跟着笔尖翻到下面");
    const before = await p.js(inked("tablet"));
    await sleep(1500);
    check(before > 0 && await p.js(inked("tablet")) === before, "写完就停");
    await p.close();
  });

  await Promise.all([...pages, ...sizes, intro]);
  await group("文件", async (check) => check(missing.filter((m) => m !== "/favicon.ico").length === 0, `没有找不到的文件${missing.join("、")}`));
} finally {
  chrome.removeAllListeners("exit");
  chrome.kill();
  server.close();
  await sleep(300);
  rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
}
console.log(failed ? `${failed} 项没过` : "全部通过");
process.exit(failed ? 1 : 0);
