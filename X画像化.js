// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: deep-green; icon-glyph: magic;
const THEME = "light";
const SCALE = 4;
const WIDTH = 402;
const SHOW_STATS = true;
const SHOW_QUOTE = true;
const FULL_MEDIA = true;
const NAME_BY = "id";
const THREAD = true;
const THREAD_MAX = 25;
const THREAD_ANY = true;
const TEXT_SIZE = 0.93;
const LINK_CARD = true;

const C = THEME === "light"
  ? { bg: "#ffffff", text: "#0f1419", sub: "#536471", line: "#eff3f4", link: "#1d9bf0" }
  : { bg: "#000000", text: "#e7e9ea", sub: "#71767b", line: "#2f3336", link: "#1d9bf0" };

function getInput() {
  const cands = [
    args.shortcutParameter,
    args.urls && args.urls[0],
    args.plainTexts && args.plainTexts[0],
    Pasteboard.paste(),
  ];
  for (const c of cands) {
    if (!c) continue;
    const s = typeof c === "string" ? c : JSON.stringify(c);
    if (/(?:x|twitter)\.com\/[^/?#\s]+\/status(?:es)?\/\d+/.test(s)) return s;
  }
  return "";
}

const input = getInput();
const m = input.match(/(?:x|twitter)\.com\/([^/?#\s]+)\/status(?:es)?\/(\d+)/);
if (!m) throw new Error("XのポストURLが見つかりません");
const [, user, id] = m;

async function fetchTweet(screen, tid) {
  const r = new Request(`https://api.fxtwitter.com/${screen || "i"}/status/${tid}`);
  r.headers = { "User-Agent": "XPostImage/1.0 (Scriptable)" };
  const j = await r.loadJSON();
  if (!j || !j.tweet) throw new Error("ポストを取得できませんでした：" + (j && j.message || "不明なエラー"));
  return j.tweet;
}
const t = await fetchTweet(user, id);

function parentOf(tw) {
  const rt = tw.replying_to;
  const pid = tw.replying_to_status || (rt && typeof rt === "object" && (rt.status || rt.post)) || null;
  const pname = typeof rt === "string" ? rt : (rt && rt.screen_name) || "";
  return pid ? { id: String(pid), name: pname } : null;
}
const me = ((t.author && t.author.screen_name) || user).toLowerCase();
const chain = [t];
if (THREAD) {
  let cur = t;
  while (chain.length < THREAD_MAX) {
    const p = parentOf(cur);
    if (!p) break;
    if (!THREAD_ANY && p.name && p.name.toLowerCase() !== me) break;
    let pt;
    try { pt = await fetchTweet(p.name || (THREAD_ANY ? "i" : me), p.id); } catch (e) { break; }
    if (!pt.author) break;
    if (!THREAD_ANY && String(pt.author.screen_name).toLowerCase() !== me) break;
    chain.unshift(pt);
    cur = pt;
  }
}

const imgCache = new Map();
async function toDataURL(url) {
  if (!url) return null;
  if (imgCache.has(url)) return imgCache.get(url);
  let out = null;
  try {
    const d = await new Request(url).load();
    const mime = /\.png(\?|$)/i.test(url) || /format=png/.test(url) ? "image/png" : "image/jpeg";
    out = `data:${mime};base64,${d.toBase64String()}`;
  } catch (e) {}
  imgCache.set(url, out);
  return out;
}

function largeImg(url) {
  if (!url) return url;
  if (/pbs\.twimg\.com\/media\/[^?]+\.\w+/.test(url)) return url.split("?")[0] + "?name=large";
  return url;
}

function esc(s) {
  return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function richText(s) {
  let h = esc(s);
  h = h.replace(/https?:\/\/[^\s<]+/g, u => {
    let d = u.replace(/^https?:\/\/(www\.)?/, "");
    if (d.length > 30) d = d.slice(0, 29) + "…";
    return `<span class="lk">${d}</span>`;
  });
  h = h.replace(/(^|[^\w@])@(\w{1,15})/g, '$1<span class="lk">@$2</span>');
  h = h.replace(/(^|[\s　])([#＃][^\s　#＃<]+)/g, '$1<span class="lk">$2</span>');
  return h.replace(/\n/g, "<br>");
}

function fmt(n) {
  if (n == null) return "";
  n = Number(n);
  const f = (v, u) => (v >= 10 ? Math.floor(v) : Math.floor(v * 10) / 10) + u;
  if (n >= 1e8) return f(n / 1e8, "億");
  if (n >= 1e4) return f(n / 1e4, "万");
  return String(n);
}

function shortDate(ts) {
  const d = ts ? new Date(ts * 1000) : new Date();
  const p2 = n => String(n).padStart(2, "0");
  return `${d.getFullYear()}/${p2(d.getMonth() + 1)}/${p2(d.getDate())}`;
}

function jpDate(ts) {
  const d = ts ? new Date(ts * 1000) : new Date();
  const p2 = n => String(n).padStart(2, "0");
  return `${d.getHours()}:${p2(d.getMinutes())} · ${d.getFullYear()}/${p2(d.getMonth() + 1)}/${p2(d.getDate())}`;
}

function avatarUrl(a) {
  const u = a && (a.avatar_url || a.profile_image_url);
  return u ? u.replace(/_(normal|bigger|mini|200x200)\./, "_400x400.") : null;
}

function mediaList(tw) {
  const md = tw.media || {};
  if (Array.isArray(md.all) && md.all.length) return md.all;
  return [...(md.photos || []), ...(md.videos || [])];
}

async function mediaHTML(list, maxH, inner) {
  if (!list.length) return "";
  const items = await Promise.all(list.slice(0, 4).map(async it => {
    const isVid = it.type && it.type !== "photo";
    const src = await toDataURL(isVid ? (it.thumbnail_url || it.url) : largeImg(it.url));
    return { src, isVid, w: it.width || 16, h: it.height || 9 };
  }));
  const n = items.length;
  const cell = (it, extra = "") =>
    `<div class="mi ib" style="${extra}">${pic(it.src)}${it.isVid ? '<div class="play"><svg viewBox="0 0 24 24" width="50" height="50"><path fill="#fff" d="M7.4 5.5L18.9 12L7.4 18.5Z"/></svg></div>' : ""}</div>`;

  if (n === 1) {
    const it = items[0];
    const full = Math.round(inner * it.h / it.w);
    const h = FULL_MEDIA ? full : Math.min(full, maxH);
    return `<div class="media" style="height:${h}px">${cell(it, "width:100%;height:100%")}</div>`;
  }
  const H = Math.round(inner * 9 / 16);
  if (n === 2) {
    return `<div class="media grid" style="height:${H}px;grid-template-columns:1fr 1fr">${items.map(i => cell(i)).join("")}</div>`;
  }
  if (n === 3) {
    return `<div class="media grid" style="height:${H}px;grid-template-columns:1fr 1fr;grid-template-rows:1fr 1fr">
      ${cell(items[0], "grid-row:1 / span 2")}${cell(items[1])}${cell(items[2])}</div>`;
  }
  return `<div class="media grid" style="height:${H}px;grid-template-columns:1fr 1fr;grid-template-rows:1fr 1fr">${items.map(i => cell(i)).join("")}</div>`;
}

const pic = src => src ? `<img class="cv" src="${src}">` : "";

const badgeColor = a => { const ty = a && a.verification && a.verification.type; return ty === "business" ? "#e2b719" : ty === "government" ? "#829aab" : "#1d9bf0"; };
const badgeSvg = (a, size = 18) => `<svg class="bd" viewBox="0 0 24 24" width="${size}" height="${size}"><g fill="${badgeColor(a)}"><circle cx="12" cy="12" r="8"/><circle cx="18.90" cy="12.00" r="3.7"/><circle cx="16.88" cy="16.88" r="3.7"/><circle cx="12.00" cy="18.90" r="3.7"/><circle cx="7.12" cy="16.88" r="3.7"/><circle cx="5.10" cy="12.00" r="3.7"/><circle cx="7.12" cy="7.12" r="3.7"/><circle cx="12.00" cy="5.10" r="3.7"/><circle cx="16.88" cy="7.12" r="3.7"/></g><path d="M7.7 12.2l2.9 2.9 5.7-6" stroke="#fff" stroke-width="2.3" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
const isVerified = a => !!(a && (a.verified || (a.verification && a.verification.verified)));

const SW = 'fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"';
const ico = {
  reply: `<path ${SW} d="M10.5 4.5h3a7 7 0 010 14H12l-5.5 3.2v-4A7 7 0 0110.5 4.5z"/>`,
  rt: `<path ${SW} d="M2.5 8L6 4.5 9.5 8M6 5v10.5a3 3 0 003 3h4M21.5 16L18 19.5 14.5 16M18 19V8.5a3 3 0 00-3-3h-4"/>`,
  like: `<path ${SW} d="M12 20s-8-4.6-8-10.4C4 6.9 6 5 8.4 5c1.6 0 2.9.8 3.6 2.1C12.7 5.8 14 5 15.6 5 18 5 20 6.9 20 9.6 20 15.4 12 20 12 20z"/>`,
  views: `<path ${SW} d="M5 20v-7M10 20V5M15 20v-9M20 20V9"/>`,
  bm: `<path ${SW} d="M6.5 5.5a1.5 1.5 0 011.5-1.5h8a1.5 1.5 0 011.5 1.5V20.5L12 16.6l-5.5 3.9z"/>`,
  link: `<path ${SW} d="M10 14a4 4 0 005.7 0l3-3a4 4 0 00-5.7-5.7l-1 1M14 10a4 4 0 00-5.7 0l-3 3a4 4 0 005.7 5.7l1-1"/>`,
  share: `<path ${SW} d="M12 15V4.5M7.5 9L12 4.5 16.5 9M4.5 14.5v4a2 2 0 002 2h11a2 2 0 002-2v-4"/>`,
};
const svg = (k, size = 22) => `<svg viewBox="0 0 24 24" width="${size}" height="${size}">${ico[k]}</svg>`;
const stat = (k, n, size) => `<span class="st">${svg(k, size)}${n ? `<span>${fmt(n)}</span>` : ""}</span>`;

async function quoteHTML(q, inner) {
  if (!SHOW_QUOTE || !q) return "";
  const qa = q.author || {};
  const qav = await toDataURL(avatarUrl(qa));
  const qm = await mediaHTML(mediaList(q), 300, inner - 26);
  return `<div class="quote">
    <div class="qh"><div class="qav ib">${pic(qav)}</div>
      <span class="qn">${esc(qa.name)}</span>${isVerified(qa) ? badgeSvg(qa, 15) : ""}
      <span class="sub">@${esc(qa.screen_name)}</span></div>
    <div class="qt">${richText(q.text)}</div>
    ${qm ? `<div style="padding:0 12px 12px">${qm}</div>` : ""}
  </div>`;
}

function decodeEnt(s) {
  return String(s || "")
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(+d))
    .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").trim();
}
function getMeta(html, keys) {
  const tags = html.match(/<meta\b[^>]*>/gi) || [];
  for (const key of keys) {
    for (const tag of tags) {
      const k = tag.match(/\b(?:property|name)\s*=\s*["']([^"']+)["']/i);
      if (!k || k[1].toLowerCase() !== key) continue;
      const c = tag.match(/\bcontent\s*=\s*"([^"]*)"/i) || tag.match(/\bcontent\s*=\s*'([^']*)'/i);
      if (c && c[1].trim()) return decodeEnt(c[1]);
    }
  }
  return "";
}
const cut = (s, n) => (s = String(s || "").replace(/\s+/g, " ").trim()).length > n ? s.slice(0, n - 1) + "…" : s;
const isXUrl = u => /^https?:\/\/(www\.|mobile\.)?(x|twitter)\.com\//i.test(u);

async function linkCard(tw, inner) {
  if (!LINK_CARD || !tw.text || tw.quote || mediaList(tw).length) return null;
  const urls = (tw.text.match(/https?:\/\/[^\s<]+/g) || []).filter(u => !isXUrl(u));
  if (!urls.length) return null;
  const url = urls[urls.length - 1];
  let html = "";
  try {
    const r = new Request(url);
    r.headers = { "User-Agent": "Twitterbot/1.0", "Accept-Language": "ja,en;q=0.8" };
    r.timeoutInterval = 10;
    html = await r.loadString();
  } catch (e) { return null; }
  const title = getMeta(html, ["og:title", "twitter:title"]) || decodeEnt((html.match(/<title[^>]*>([^<]*)<\/title>/i) || [])[1]);
  if (!title) return null;
  const desc = getMeta(html, ["og:description", "twitter:description", "description"]);
  let img = getMeta(html, ["og:image", "og:image:url", "twitter:image", "twitter:image:src"]);
  const origin = (url.match(/^https?:\/\/[^\/?#]+/) || [""])[0];
  if (img && img.startsWith("//")) img = "https:" + img;
  else if (img && img.startsWith("/")) img = origin + img;
  const type = getMeta(html, ["twitter:card"]);
  const domain = origin.replace(/^https?:\/\/(www\.)?/, "");
  const src = img ? await toDataURL(img) : null;

  let out;
  if (src && type !== "summary") {
    const h = Math.round(inner / 1.91);
    out = `<div class="lc-big ib" style="height:${h}px">${pic(src)}<div class="lc-ov">${esc(cut(title, 40))}</div></div>
      <div class="lc-from sub">場所: ${esc(domain)}</div>`;
  } else {
    const thumb = src ? `<div class="lc-th ib">${pic(src)}</div>`
      : `<div class="lc-th lc-noimg">${svg("link", 30)}</div>`;
    out = `<div class="lc-sm">${thumb}<div class="lc-tx">
        <div class="sub">${esc(domain)}</div>
        <div>${esc(cut(title, 44))}</div>
        ${desc ? `<div class="sub">${esc(cut(desc, 40))}</div>` : ""}
      </div></div>`;
  }
  const text = tw.text.replace(/\s*$/, "").endsWith(url) ? tw.text.replace(/\s*$/, "").slice(0, -url.length).replace(/\s+$/, "") : tw.text;
  return { html: out, text };
}

function stripReplyMentions(tw, text) {
  if (!text || !(tw.replying_to || tw.replying_to_status)) return text;
  return text.replace(/^(?:\s*@\w{1,15})+\s*/, "");
}

async function upperHTML(tw, last = false) {
  const ua = tw.author || {};
  const av = await toDataURL(avatarUrl(ua));
  const inner = WIDTH - 32 - 50;
  const md = await mediaHTML(mediaList(tw), 520, inner);
  const qt = await quoteHTML(tw.quote, inner);
  const lc = await linkCard(tw, inner);
  const body = stripReplyMentions(tw, lc ? lc.text : tw.text);
  const st = SHOW_STATS ? `<div class="bar sm">${stat("reply", tw.replies, 18)}${stat("rt", tw.retweets, 18)}${stat("like", tw.likes, 18)}${stat("views", tw.views, 18)}<span class="st">${svg("bm", 18)}</span><span class="st">${svg("share", 18)}</span></div>` : "";
  return `<div class="tl">
    <div class="tl-l"><div class="av ib">${pic(av)}</div>${last ? "" : '<div class="tl-line"></div>'}</div>
    <div class="tl-r">
      <div class="tl-h"><span class="qn tl-nm">${esc(ua.name)}</span>${isVerified(ua) ? badgeSvg(ua, 16) : ""}<span class="sub tl-id">@${esc(ua.screen_name)}</span><span class="sub tl-dt">·&nbsp;${shortDate(tw.created_timestamp)}</span></div>
      ${body ? `<div class="tl-tx">${richText(body)}</div>` : ""}
      ${md}${qt}${lc ? `<div class="lc">${lc.html}</div>` : ""}${st}
    </div>
  </div>`;
}

const a = t.author || {};
let bodyHTML = "";
if (chain.length > 1) {
  for (let i = 0; i < chain.length; i++) bodyHTML += await upperHTML(chain[i], i === chain.length - 1);
} else {
  const avatar = await toDataURL(avatarUrl(a));
  const media = await mediaHTML(mediaList(t), 520, WIDTH - 32);
  const quote = await quoteHTML(t.quote, WIDTH - 32);
  const card = await linkCard(t, WIDTH - 32);
  const mainText = stripReplyMentions(t, card ? card.text : t.text);
  const bookmarks = t.bookmarks ?? t.bookmark_count;
  const stats = SHOW_STATS ? `
    <div class="meta sub">${jpDate(t.created_timestamp)}${t.views ? ` · <b>${fmt(t.views)}</b>回表示` : ""}</div>
    <div class="bar">${stat("reply", t.replies)}${stat("rt", t.retweets)}${stat("like", t.likes)}${stat("bm", bookmarks)}<span class="st">${svg("share")}</span></div>`
    : `<div class="meta sub">${jpDate(t.created_timestamp)}</div>`;
  bodyHTML = `
  <div class="hd">
    <div class="av ib">${pic(avatar)}</div>
    <div><div class="nm">${esc(a.name)}${isVerified(a) ? badgeSvg(a) : ""}</div>
    <div class="hn sub">@${esc(a.screen_name || user)}</div></div>
  </div>
  ${mainText ? `<div class="tx">${richText(mainText)}</div>` : ""}
  ${media}
  ${quote}
  ${card ? `<div class="lc">${card.html}</div>` : ""}
  ${stats}`;
}

const fs = n => Math.round(n * TEXT_SIZE * 10) / 10;
const html = `<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=${WIDTH + 40}">
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{background:transparent;padding:20px;font-family:-apple-system,"Hiragino Sans","Hiragino Kaku Gothic ProN",sans-serif;-webkit-font-smoothing:antialiased}
#card{width:${WIDTH}px;background:${C.bg};color:${C.text};padding:16px 16px 4px;}
.sub{color:${C.sub}}
.lk{color:${C.link}}
.hd{display:flex;align-items:center;margin-bottom:12px}
.av{width:40px;height:40px;border-radius:50%;margin-right:10px;flex:none;background-color:${C.line}}
.nm{font-weight:700;font-size:${fs(16)}px;display:flex;align-items:center;gap:3px}
.bd{flex:none}
.hn{font-size:${fs(15)}px;margin-top:1px}
.tx{font-size:${fs(17)}px;line-height:1.5;word-break:break-word;margin-bottom:12px}
.media{border:1px solid ${C.line};border-radius:16px;overflow:hidden;margin-bottom:12px;position:relative}
.grid{display:grid;gap:2px}
.mi{position:relative;background-color:${C.line};min-height:0}
.play{position:absolute;left:50%;top:50%;width:66px;height:66px;margin:-33px 0 0 -33px;border-radius:50%;background:rgba(0,0,0,.55);display:flex;align-items:center;justify-content:center}
.quote{border:1px solid ${C.line};border-radius:16px;overflow:hidden;margin-bottom:12px}
.qh{display:flex;align-items:center;gap:4px;padding:12px 12px 4px;font-size:${fs(15)}px}
.qav{width:20px;height:20px;border-radius:50%;margin-right:2px;flex:none}
.ib{position:relative;overflow:hidden}
.cv{position:absolute;left:0;top:0;width:100%;height:100%;display:block}
.qn{font-weight:700}
.qt{font-size:${fs(15)}px;line-height:1.45;padding:0 12px 12px;word-break:break-word}
.meta{font-size:${fs(15)}px;padding:6px 0 10px}
.meta b{color:${C.text};font-weight:700}
.bar{display:flex;justify-content:space-between;align-items:center;padding:8px 0 10px;margin:0 -6px;color:${C.sub};font-size:${fs(15)}px}
.st{display:flex;align-items:center;gap:8px}
.bar.sm{font-size:${fs(13)}px;padding:2px 0 0;margin:0 -4px;gap:0}
.bar.sm .st{gap:4px}
.lc{margin-bottom:12px}
.lc-big{border:1px solid ${C.line};border-radius:16px}
.lc-ov{position:absolute;left:12px;bottom:12px;max-width:calc(100% - 24px);background:rgba(0,0,0,.77);color:#fff;font-size:${fs(13)}px;line-height:18px;padding:0 5px;border-radius:4px;white-space:nowrap;overflow:hidden}
.lc-from{font-size:${fs(13)}px;margin:4px 0 0 12px}
.lc-sm{display:flex;border:1px solid ${C.line};border-radius:16px;overflow:hidden;min-height:112px}
.lc-th{width:112px;flex:none;border-right:1px solid ${C.line}}
.lc-noimg{border-radius:15px 0 0 15px;display:flex;align-items:center;justify-content:center;color:${C.sub};background:${THEME === "light" ? "#f7f9f9" : "#16181c"}}
.lc-tx{flex:1;min-width:0;padding:10px 12px;font-size:${fs(15)}px;line-height:1.35;display:flex;flex-direction:column;justify-content:center;gap:2px;word-break:break-word}
.tl{display:flex;gap:10px}
.tl-l{width:40px;flex:none;display:flex;flex-direction:column;align-items:center}
.tl-l .av{margin-right:0;margin-top:4px}
.tl-line{width:2px;flex:1;background:${C.line};margin:4px 0}
.tl-r{flex:1;min-width:0;padding-bottom:14px}
.tl-h{display:flex;align-items:center;gap:3px;font-size:${fs(15)}px;white-space:nowrap;overflow:hidden}
.tl-h > *{flex:none}
.tl-id{margin-left:2px}
.tl-dt{margin-left:4px}
.tl-tx{font-size:${fs(15)}px;line-height:1.45;word-break:break-word;margin:2px 0 10px}
</style></head><body>
<div id="card">
  ${bodyHTML}
</div>
</body></html>`;

const h2c = await new Request("https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js").loadString();
const wv = new WebView();
await wv.loadHTML(html.replace("</head>", `<script>${h2c}</script></head>`));

const b64 = await wv.evaluateJavaScript(`
(async () => {
  const load = im => new Promise(r => { if (im.complete && im.naturalWidth) r(); else { im.onload = im.onerror = () => r(); } });
  if (document.fonts) await document.fonts.ready;
  await Promise.all(Array.from(document.images).map(load));

  const shorten = (h, sp) => {
    let t = sp.textContent;
    while (h.scrollWidth > h.clientWidth && t.length > 1) { t = t.slice(0, -1); sp.textContent = t + "…"; }
    return h.scrollWidth <= h.clientWidth;
  };
  document.querySelectorAll(".tl-h").forEach(h => {
    if (h.scrollWidth <= h.clientWidth) return;
    const id = h.querySelector(".tl-id"), nm = h.querySelector(".tl-nm");
    if (id && shorten(h, id)) return;
    if (id && h.scrollWidth > h.clientWidth) id.remove();
    if (nm) shorten(h, nm);
  });

  const el = document.getElementById("card");
  const cw = el.offsetWidth, ch = el.offsetHeight;
  let s = ${SCALE};
  const MAX_PX = 16000000, MAX_SIDE = 16000;
  if (cw * ch * s * s > MAX_PX) s = Math.sqrt(MAX_PX / (cw * ch));
  if (ch * s > MAX_SIDE) s = MAX_SIDE / ch;

  const rrect = (x, l, t, w, h, r) => {
    r = Math.max(0, Math.min(r, w / 2, h / 2));
    x.beginPath();
    x.moveTo(l + r, t); x.lineTo(l + w - r, t); x.arcTo(l + w, t, l + w, t + r, r);
    x.lineTo(l + w, t + h - r); x.arcTo(l + w, t + h, l + w - r, t + h, r);
    x.lineTo(l + r, t + h); x.arcTo(l, t + h, l, t + h - r, r);
    x.lineTo(l, t + r); x.arcTo(l, t, l + r, t, r);
    x.closePath();
  };
  const unclip = new Set();

  for (const img of Array.from(document.querySelectorAll("img.cv"))) {
    const box = img.parentElement, br = box.getBoundingClientRect();
    if (!br.width || !br.height || !img.naturalWidth) continue;
    const W = Math.round(br.width * s), H = Math.round(br.height * s);
    const c = document.createElement("canvas"); c.width = W; c.height = H;
    const x = c.getContext("2d");
    x.imageSmoothingEnabled = true; x.imageSmoothingQuality = "high";
    const iw = img.naturalWidth, ih = img.naturalHeight, k = Math.max(W / iw, H / ih);
    x.drawImage(img, (W - iw * k) / 2, (H - ih * k) / 2, iw * k, ih * k);

    let round = false;
    for (let a = box; a && a !== el.parentElement; a = a.parentElement) {
      const cs = getComputedStyle(a);
      const r = parseFloat(cs.borderTopLeftRadius) || 0;
      if (!r || cs.overflow !== "hidden") continue;
      const ar = a.getBoundingClientRect();
      const bl = a.clientLeft, bt = a.clientTop;
      x.globalCompositeOperation = "destination-in";
      rrect(x, (ar.left + bl - br.left) * s, (ar.top + bt - br.top) * s, a.clientWidth * s, a.clientHeight * s, Math.max(0, r - bl) * s);
      x.fill();
      round = true;
      unclip.add(a);
    }
    img.src = round ? c.toDataURL("image/png") : c.toDataURL("image/jpeg", 0.95);
    c.width = c.height = 0;
    img.style.cssText = "position:absolute;left:0;top:0;width:100%;height:100%;display:block";
    await load(img);
  }
  unclip.forEach(a => { a.style.overflow = "visible"; });
  document.querySelectorAll(".mi").forEach(m => { m.style.backgroundColor = "transparent"; });

  for (const sv of Array.from(el.querySelectorAll("svg"))) {
    const r = sv.getBoundingClientRect();
    if (!r.width || !r.height) continue;
    const W = Math.round(r.width * s), H = Math.round(r.height * s);
    const cl = sv.cloneNode(true);
    cl.setAttribute("xmlns", "http://www.w3.org/2000/svg");
    cl.setAttribute("width", W); cl.setAttribute("height", H);
    cl.removeAttribute("style"); cl.removeAttribute("class");
    const xml = new XMLSerializer().serializeToString(cl).replace(/currentColor/g, getComputedStyle(sv).color);
    const src = new Image();
    src.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(xml);
    await load(src);
    const c = document.createElement("canvas"); c.width = W; c.height = H;
    c.getContext("2d").drawImage(src, 0, 0, W, H);
    const out = document.createElement("img");
    out.src = c.toDataURL("image/png");
    c.width = c.height = 0;
    out.setAttribute("class", sv.getAttribute("class") || "");
    out.style.cssText = (sv.getAttribute("style") || "") + ";width:" + r.width + "px;height:" + r.height + "px;flex:none;display:block";
    sv.replaceWith(out);
    await load(out);
  }

  const canvas = await html2canvas(el, { scale: s, backgroundColor: "${C.bg}", windowWidth: ${WIDTH + 40}, logging: false });
  return canvas.toDataURL("image/png").split(",")[1];
})()
  .then(v => completion(v))
  .catch(e => completion("ERR:" + e));
0;
`, true);

if (!b64 || String(b64).startsWith("ERR:")) throw new Error("画像化に失敗しました：" + b64);

const firstTs = chain[0].created_timestamp;
const pd = firstTs ? new Date(firstTs * 1000) : new Date();
const p2 = n => String(n).padStart(2, "0");
const stamp = `${pd.getFullYear()}${p2(pd.getMonth() + 1)}${p2(pd.getDate())}_${p2(pd.getHours())}${p2(pd.getMinutes())}${p2(pd.getSeconds())}`;
const fa = chain[0].author || a;
const acct = (NAME_BY === "name" ? (fa.name || fa.screen_name || user) : (fa.screen_name || user))
  .replace(/[\/:*?"<>|\n\r]/g, "").trim() || user;
const fileName = `${acct}_${stamp}.png`;

const fromShortcut = args.shortcutParameter != null;
if (fromShortcut) {
  Script.setShortcutOutput({ name: fileName, base64: b64 });
} else {
  const img = Image.fromData(Data.fromBase64String(b64));
  await Photos.save(img);
  if (config.runsInApp) await QuickLook.present(img);
}
Script.complete();
