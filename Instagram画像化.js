// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: purple; icon-glyph: magic;
const THEME = "light";
const CARD_WIDTH = 420;
const MAX_SCALE = 3;
const FONT_SIZE = 12.5;
const SHOW_DATE = true;
const SHOW_MUSIC = true;
const SHOW_LOCATION = true;
const PREVIEW_IN_APP = true;

const UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
const IG_APP_ID = "936619743392459";
const H2C_URL = "https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js";

try {
  let url = getInputURL();
  if (config.runsInApp && !args.shortcutParameter) url = await appMenu(url);
  if (url) {
    const m = url.match(/instagram\.com\/(?:[^\/?#]+\/)?(?:p|reels?|tv)\/([A-Za-z0-9_-]+)/);
    if (!m) throw new Error("InstagramのURLが見つかりませんでした");
    const code = m[1];

    const post = await fetchPost(code);
    if (!post || post.error || !post.image) {
      throw new Error("投稿データを取得できませんでした（非公開・削除済み・埋め込み不可の可能性）\n" + ((post && post.error) || ""));
    }

    const info = await fetchInfo(code).catch(() => ({}));
    Object.keys(info).forEach((k) => {
      if (info[k] !== null && info[k] !== undefined) post[k] = info[k];
    });

    const [imageURI, avatarURI] = await Promise.all([toDataURI(post.image), toDataURI(post.avatar)]);
    if (!imageURI) throw new Error("画像のダウンロードに失敗しました");

    const img = await renderImage(buildHTML(post, imageURI, avatarURI));
    const name = fileName(post);

    if (args.shortcutParameter !== undefined && args.shortcutParameter !== null) {
      Script.setShortcutOutput({ name: name, image: Data.fromPNG(img).toBase64String() });
    } else {
      Photos.save(img);
      if (config.runsInApp && PREVIEW_IN_APP) await QuickLook.present(img);
      Script.setShortcutOutput({ name: name, saved: true });
    }
  }
} catch (e) {
  const msg = String((e && e.message) || e);
  if (config.runsInApp) {
    const a = new Alert();
    a.title = "IG画像化";
    a.message = msg;
    a.addAction("OK");
    await a.present();
  }
  Script.setShortcutOutput({ error: msg });
}
Script.complete();

function getInputURL() {
  const cands = [];
  if (args.shortcutParameter) cands.push(String(args.shortcutParameter));
  if (args.urls && args.urls.length) cands.push(...args.urls.map(String));
  if (args.plainTexts && args.plainTexts.length) cands.push(...args.plainTexts.map(String));
  if (config.runsInApp) cands.push(Pasteboard.paste() || "");
  for (const c of cands) {
    const u = (c.match(/https?:\/\/[^\s]*instagram\.com\/[^\s]+/) || [])[0];
    if (u) return u;
  }
  return null;
}

async function appMenu(url) {
  const a = new Alert();
  a.title = "IG画像化";
  a.message = "再投稿数・楽曲・位置情報・日時の取得には、ここでのInstagramログインが必要です（Safariやアプリのログインとは別）。";
  if (url) a.addAction("クリップボードのURLで実行");
  a.addAction("Instagramにログイン");
  a.addCancelAction("閉じる");
  const i = await a.present();
  if (i === -1) return null;
  if (url && i === 0) return url;
  const wv = new WebView();
  await wv.loadURL("https://www.instagram.com/accounts/login/");
  await wv.present(true);
  return null;
}

async function fetchPost(code) {
  const wv = new WebView();
  const req = new Request(`https://www.instagram.com/p/${code}/embed/captioned/`);
  req.headers = { "User-Agent": UA };
  await wv.loadRequest(req);
  return await wv.evaluateJavaScript("(" + extractEmbed.toString() + ")()", true);
}

function extractEmbed() {
  const t0 = Date.now();

  const pickSrc = (img) => {
    if (!img) return null;
    const ss = img.getAttribute("srcset");
    if (ss) {
      let best = null, bw = 0;
      ss.split(",").forEach((p) => {
        const parts = p.trim().split(/\s+/);
        const w = parseInt(parts[1]) || 0;
        if (parts[0] && w >= bw) { bw = w; best = parts[0]; }
      });
      if (best) return best;
    }
    return img.currentSrc || img.src || null;
  };
  const cnt = (o) => (o && typeof o.count === "number") ? o.count : null;

  const fromJSON = () => {
    const scripts = document.querySelectorAll("script");
    for (let k = 0; k < scripts.length; k++) {
      const t = scripts[k].textContent || "";
      const i = t.indexOf('"contextJSON":"');
      if (i < 0) continue;
      try {
        const m = t.slice(i).match(/^"contextJSON":("(?:\\.|[^"\\])*")/);
        if (!m) continue;
        const ctx = JSON.parse(JSON.parse(m[1]));
        const sm = ctx && ctx.gql_data && ctx.gql_data.shortcode_media;
        if (!sm) continue;
        const kids = sm.edge_sidecar_to_children && sm.edge_sidecar_to_children.edges;
        const first = kids && kids.length ? kids[0].node : sm;
        const capEdges = sm.edge_media_to_caption && sm.edge_media_to_caption.edges;
        const owner = sm.owner || {};
        const mi = sm.clips_music_attribution_info;
        return {
          username: owner.username || "",
          verified: !!owner.is_verified,
          avatar: owner.profile_pic_url || null,
          image: first.display_url || sm.display_url || sm.thumbnail_src || null,
          count: kids ? kids.length : 1,
          caption: capEdges && capEdges.length ? capEdges[0].node.text : "",
          timestamp: sm.taken_at_timestamp || null,
          likes: cnt(sm.edge_liked_by) !== null ? cnt(sm.edge_liked_by) : cnt(sm.edge_media_preview_like),
          comments: cnt(sm.edge_media_to_comment) !== null ? cnt(sm.edge_media_to_comment) : cnt(sm.edge_media_to_parent_comment),
          location: sm.location && sm.location.name ? sm.location.name : null,
          music: mi && (mi.artist_name || mi.song_name) ? { artist: mi.artist_name || "", title: mi.song_name || "" } : null,
        };
      } catch (e) {}
    }
    return null;
  };

  const fromDOM = () => {
    const imgEl = document.querySelector("img.EmbeddedMediaImage") || document.querySelector(".EmbeddedMedia img");
    const capEl = document.querySelector(".Caption");
    if (!imgEl && !capEl) return null;
    let caption = "";
    if (capEl) {
      const c = capEl.cloneNode(true);
      c.querySelectorAll(".CaptionUsername, .CaptionComments").forEach((e) => e.remove());
      c.style.cssText = "position:absolute;left:-99999px;top:0;width:600px;";
      document.body.appendChild(c);
      caption = (c.innerText || c.textContent || "").trim();
      c.remove();
    }
    const userEl = document.querySelector(".UsernameText") || document.querySelector(".CaptionUsername") || document.querySelector(".Username");
    const avEl = document.querySelector(".Avatar img") || document.querySelector("img.AvatarImage");
    return {
      username: userEl ? userEl.textContent.trim() : "",
      verified: !!document.querySelector(".VerifiedSprite, .Verified"),
      avatar: pickSrc(avEl),
      image: pickSrc(imgEl),
      caption: caption,
    };
  };

  const tick = () => {
    const r = fromJSON() || fromDOM();
    if (r && r.image) return completion(r);
    if (Date.now() - t0 > 10000) return completion(r || { error: "page: " + (document.title || "no data") });
    setTimeout(tick, 300);
  };
  tick();
}

async function fetchInfo(code) {
  const wv = new WebView();
  const req = new Request(`https://www.instagram.com/p/${code}/`);
  req.headers = { "User-Agent": UA };
  await wv.loadRequest(req);
  const js = "(" + extractInfo.toString() + ")(" + JSON.stringify(code) + "," + JSON.stringify(IG_APP_ID) + ")";
  return (await wv.evaluateJavaScript(js, true)) || {};
}

function extractInfo(code, appId) {
  const A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  let id = BigInt(0);
  for (const ch of code.slice(0, 11)) id = id * BigInt(64) + BigInt(A.indexOf(ch));

  const num = (v) => (typeof v === "number" ? v : null);

  fetch("/api/v1/media/" + id.toString() + "/info/", {
    credentials: "include",
    headers: { "X-IG-App-ID": appId, "X-Requested-With": "XMLHttpRequest" },
  })
    .then((res) => (res.status === 200 ? res.json() : null))
    .then((j) => {
      const it = j && j.items && j.items[0];
      if (!it) return completion({});

      let music = null;
      const mi = (it.music_metadata && it.music_metadata.music_info) || (it.clips_metadata && it.clips_metadata.music_info);
      const ai = mi && mi.music_asset_info;
      if (ai && (ai.display_artist || ai.title)) {
        music = { artist: ai.display_artist || "", title: ai.title || "" };
      } else {
        const os = it.clips_metadata && it.clips_metadata.original_sound_info;
        if (os && os.original_audio_title) {
          music = { artist: (os.ig_artist && os.ig_artist.username) || "", title: os.original_audio_title };
        }
      }

      completion({
        timestamp: num(it.taken_at),
        likes: num(it.like_count),
        comments: num(it.comment_count),
        count: num(it.carousel_media_count),
        reposts: num(it.media_repost_count) !== null ? num(it.media_repost_count) : num(it.repost_count),
        music: music,
        location: it.location && it.location.name ? it.location.name : null,
      });
    })
    .catch(() => completion({}));
}

async function toDataURI(url) {
  if (!url) return null;
  try {
    const r = new Request(url);
    r.headers = { "User-Agent": UA, "Referer": "https://www.instagram.com/" };
    const img = await r.loadImage();
    return "data:image/jpeg;base64," + Data.fromJPEG(img).toBase64String();
  } catch (e) {
    return null;
  }
}

function toSvgURI(svg) {
  return "data:image/svg+xml;base64," + Data.fromString(svg).toBase64String();
}
function lineIcon(inner, color) {
  return toSvgURI(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="48" height="48" fill="none" stroke="${color}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${inner}</svg>`);
}
function verifiedBadge() {
  const N = 12, R = 10.7, amp = 0.06, steps = 240;
  const pts = [];
  for (let i = 0; i < steps; i++) {
    const t = (2 * Math.PI * i) / steps;
    const r = R * (1 - amp * Math.cos(N * t));
    pts.push((12 + r * Math.cos(t)).toFixed(2) + " " + (12 + r * Math.sin(t)).toFixed(2));
  }
  return toSvgURI(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="48" height="48"><path d="M${pts.join(" L")}Z" fill="#0095f6"/><path d="M7.6 12.3l3 3 5.8-6.1" fill="none" stroke="#fff" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/></svg>`);
}
function icons(color) {
  return {
    heart: lineIcon('<path d="M16.79 3.5c-1.9 0-3.6 1.04-4.79 2.72C10.81 4.54 9.11 3.5 7.21 3.5 4.33 3.5 2 5.93 2 8.93c0 5.32 8.05 10.97 9.4 11.87.37.25.83.25 1.2 0C13.95 19.9 22 14.25 22 8.93 22 5.93 19.67 3.5 16.79 3.5z"/>', color),
    comment: lineIcon('<path d="M20.66 16.94A9.5 9.5 0 1 0 17.06 20.56L21.5 21.5z"/>', color),
    repost: lineIcon('<path d="M8 18.5h4.5c3.287 0 4.931 0 6.038-.908q.304-.25.554-.554C20 15.93 20 14.288 20 11m-4-5.5h-4.5c-3.287 0-4.931 0-6.038.908a4 4 0 0 0-.554.554C4 8.07 4 9.712 4 13"/><path d="M13.5 2S17 4.578 17 5.5S13.5 9 13.5 9m-3 6S7 17.578 7 18.5s3.5 3.5 3.5 3.5"/>', color),
    share: lineIcon(`<path fill="${color}" stroke="none" d="M19.5 2a3.5 3.5 0 0 1 3.031 5.25l-7.5 12.99a3.5 3.5 0 0 1-6.41-.842l-1.768-6.594l-4.828-4.83A3.5 3.5 0 0 1 4.5 2zm-15 2a1.5 1.5 0 0 0-1.06 2.56l4.474 4.475l6.977-4.028a1 1 0 0 1 1 1.732l-6.977 4.029l1.638 6.11a1.5 1.5 0 0 0 2.747.361l7.5-12.989A1.5 1.5 0 0 0 19.5 4z"/>`, color),
    save: lineIcon('<polygon points="20 21 12 13.44 4 21 4 3 20 3 20 21"/>', color),
    music: lineIcon(`<path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3" fill="${color}"/><circle cx="18" cy="16" r="3" fill="${color}"/>`, color),
    verified: verifiedBadge(),
  };
}

function esc(s) {
  return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}
function formatCaption(text) {
  return esc(text)
    .replace(/([#＃][^\s#＃@&<>.,!?、。！？「」()（）]+)|(@[A-Za-z0-9._]+)/g, '<span class="tag">$&</span>')
    .replace(/\r?\n/g, "<br>");
}
function fileName(p) {
  const df = new DateFormatter();
  df.dateFormat = "yyyyMMdd_HHmmss";
  const d = p.timestamp ? new Date(p.timestamp * 1000) : new Date();
  const user = String(p.username || "instagram").replace(/[\\/:*?"<>|\s]/g, "_");
  return user + "_" + df.string(d) + ".png";
}

function formatDate(ts) {
  const df = new DateFormatter();
  df.dateFormat = "yyyy/MM/dd HH:mm";
  return df.string(new Date(ts * 1000));
}
function fmtCount(n) {
  const t = (x) => (Math.floor(x * 10) / 10).toFixed(1).replace(/\.0$/, "");
  if (n >= 1e8) return t(n / 1e8) + "億";
  if (n >= 1e4) return t(n / 1e4) + "万";
  return Number(n).toLocaleString("en-US");
}

function buildHTML(p, imageURI, avatarURI) {
  const c = THEME === "dark"
    ? { bg: "#000000", text: "#f5f5f5", sub: "#a8a8a8", tag: "#e0f1ff", line: "#262626", ph: "#262626", dot: "#3a3a3a", dotOn: "#5465fb" }
    : { bg: "#ffffff", text: "#000000", sub: "#737373", tag: "#3846c9", line: "#dbdbdb", ph: "#efefef", dot: "#dedfe4", dotOn: "#5465fb" };
  const ic = icons(c.text);

  const avatar = avatarURI ? `<img class="av" src="${avatarURI}">` : `<div class="av"></div>`;
  const badge = p.verified ? `<img class="vf" src="${ic.verified}">` : "";

  let sub = "";
  if (SHOW_MUSIC && p.music && (p.music.artist || p.music.title)) {
    const t = [p.music.artist, p.music.title].filter(Boolean).map(esc).join(" · ");
    sub = `<div class="sub"><img class="mi" src="${ic.music}"><span>${t}</span></div>`;
  } else if (SHOW_LOCATION && p.location) {
    sub = `<div class="sub"><span>${esc(p.location)}</span></div>`;
  }

  const stat = (icon, n) => `<div class="st"><img src="${icon}">${typeof n === "number" ? `<span>${fmtCount(n)}</span>` : ""}</div>`;
  const caption = p.caption
    ? `<div class="cap"><span class="un">${esc(p.username)}</span>&nbsp;${formatCaption(p.caption)}</div>`
    : "";
  let dots = "";
  if (p.count > 1) {
    const sizes = p.count <= 5 ? Array(p.count).fill(6) : [6, 6, 6, 4, 2];
    dots = `<div class="dots">${sizes.map((d, i) => `<div class="dc"><div class="dot${i === 0 ? " on" : ""}" style="width:${d}px;height:${d}px"></div></div>`).join("")}</div>`;
  }
  const date = SHOW_DATE && p.timestamp ? `<div class="date">${formatDate(p.timestamp)}</div>` : "";

  return `<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=${CARD_WIDTH},initial-scale=1,maximum-scale=1">
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body { -webkit-text-size-adjust: none; text-size-adjust: none; }
  body { background: ${c.bg}; width: ${CARD_WIDTH}px; }
  #card { width: ${CARD_WIDTH}px; background: ${c.bg}; color: ${c.text};
    font-family: -apple-system, "Hiragino Sans", "Hiragino Kaku Gothic ProN", sans-serif; }
  .hd { display: flex; align-items: center; padding: 10px 12px; }
  .av { width: 32px; height: 32px; border-radius: 50%; background: ${c.ph}; border: 1px solid ${c.line}; flex: none; }
  .names { margin-left: 10px; min-width: 0; }
  .hd .un { display: flex; align-items: center; font-size: 13px; }
  .un { font-weight: 600; }
  .vf { display: block; flex: none; width: 13px; height: 13px; margin-left: 4px; }
  .sub { display: flex; align-items: center; font-size: 11px; margin-top: 2px; white-space: nowrap; overflow: hidden; max-width: ${CARD_WIDTH - 70}px; }
  .mi { width: 11px; height: 11px; margin-right: 4px; flex: none; }
  .media img { display: block; width: 100%; height: auto; }
  .dots { display: flex; justify-content: center; align-items: center; height: 6px; margin-top: 12px; }
  .dc { width: 10px; display: flex; justify-content: center; align-items: center; }
  .dot { border-radius: 50%; background: ${c.dot}; }
  .dot.on { background: ${c.dotOn}; }
  .bar { display: flex; flex-wrap: nowrap; align-items: center; padding: 10px 12px 4px; white-space: nowrap; }
  .st { display: flex; flex: none; align-items: center; margin-right: 16px; }
  .st img, .bar .sv { display: block; flex: none; width: 22px; height: 22px; }
  .st span { display: block; flex: none; margin-left: 5px; padding-right: 1px; font-size: 13px; font-weight: 600; line-height: 22px; white-space: nowrap; }
  .bar .sp { flex: 1 1 0; min-width: 0; }
  .cap { padding: 6px 12px 2px; font-size: ${FONT_SIZE}px; line-height: 1.5; word-break: break-word; overflow-wrap: anywhere; }
  .tag { color: ${c.tag}; }
  .date { padding: 6px 12px 0; font-size: 10.5px; color: ${c.sub}; }
  .end { height: 12px; }
</style></head><body>
<div id="card">
  <div class="hd">${avatar}<div class="names"><div class="un">${esc(p.username)}${badge}</div>${sub}</div></div>
  <div class="media"><img src="${imageURI}"></div>
  ${dots}
  <div class="bar">
    ${stat(ic.heart, p.likes)}${stat(ic.comment, p.comments)}${stat(ic.repost, p.reposts)}${stat(ic.share, null)}
    <div class="sp"></div><img class="sv" src="${ic.save}">
  </div>
  ${caption}
  ${date}
  <div class="end"></div>
</div>
</body></html>`;
}

async function getH2C() {
  const fm = FileManager.local();
  const path = fm.joinPath(fm.libraryDirectory(), "html2canvas-1.4.1.min.js");
  if (fm.fileExists(path)) return fm.readString(path);
  const s = await new Request(H2C_URL).loadString();
  if (!s || s.indexOf("html2canvas") < 0) throw new Error("html2canvasの取得に失敗しました");
  fm.writeString(path, s);
  return s;
}

async function renderImage(html) {
  const lib = await getH2C();
  const wv = new WebView();
  await wv.loadHTML(html, "https://localhost/");
  await wv.evaluateJavaScript(lib + "\n;0");
  const res = await wv.evaluateJavaScript("(" + renderInPage.toString() + ")(" + MAX_SCALE + ")", true);
  if (!res || String(res).indexOf("data:image") !== 0) throw new Error("画像化に失敗しました: " + res);
  return Image.fromData(Data.fromBase64String(String(res).split(",")[1]));
}

function renderInPage(maxScale) {
  const card = document.getElementById("card");
  const imgs = Array.prototype.slice.call(document.images);
  Promise.all(imgs.map((i) => i.complete ? Promise.resolve() : new Promise((r) => { i.onload = r; i.onerror = r; })))
    .then(() => (document.fonts ? document.fonts.ready : null))
    .then(() => Promise.all(imgs.filter((i) => i.src.indexOf("data:image/svg") === 0).map((i) => new Promise((res) => {
      const r = i.getBoundingClientRect();
      const w = Math.round((r.width || 22) * 4), h = Math.round((r.height || 22) * 4);
      const src = new Image();
      src.onload = () => {
        try {
          const c = document.createElement("canvas");
          c.width = w; c.height = h;
          c.getContext("2d").drawImage(src, 0, 0, w, h);
          i.onload = res; i.onerror = res;
          i.src = c.toDataURL("image/png");
        } catch (e) { res(); }
      };
      src.onerror = res;
      src.width = w; src.height = h;
      src.src = i.src;
    }))))
    .then(() => {
      const rect = card.getBoundingClientRect();
      const limit = 16000000;
      const scale = Math.min(maxScale, Math.sqrt(limit / (rect.width * rect.height)));
      return html2canvas(card, { scale: scale, backgroundColor: null, logging: false, useCORS: true });
    })
    .then((cv) => completion(cv.toDataURL("image/png")))
    .catch((e) => completion("ERROR: " + ((e && e.message) || e)));
}
