// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: light-gray; icon-glyph: magic;
const STORY_THUMB = false;
const ACCOUNT_NAME = true;
const NAME_DATE_FORMAT = "yyyyMMdd_HHmmss";
const TEMP_FOLDER = "IGtemp";
const BATCH_SIZE = 10;
const BATCH_SECONDS = 80;
const PICK_SECONDS = 50;
const PICK_THUMBS = true;
const PICK_BATCH = 15;
const APP_ID = "936619743392459";
const FROM_SHORTCUT = !!(config.runsWithSiri || args.shortcutParameter || args.plainTexts && args.plainTexts.length || args.urls && args.urls.length || args.fileURLs && args.fileURLs.length);
const TEST_MODE = config.runsInApp && !FROM_SHORTCUT;
let DEBUG_INFO = "";
if (TEST_MODE) {
  {
    const login = new WebView;
    await login.loadURL("https://www.instagram.com/accounts/login/");
    await login.present(true);
    const ok = await login.evaluateJavaScript(`document.cookie.includes("ds_user_id")`);
    const done = new Alert;
    done.title = ok ? "ログインできています" : "ログインが確認できませんでした";
    done.message = ok ? "ショートカットから使えます。" : "もう一度ログインしてから閉じてください。";
    done.addAction("OK");
    await done.present();
    Script.complete();
    return;
  }
}
const candidates = [ args.shortcutParameter, ...args.urls || [], ...args.plainTexts || [], Pasteboard.pasteString() ].filter(Boolean).map((v => Array.isArray(v) ? v.join("\n") : String(v)));
const fm = FileManager.local();
const paths = [ ...args.fileURLs || [], ...candidates ].map(String).filter((s => s.startsWith("file://") || s.startsWith("/")));
for (let p of paths) {
  p = decodeURIComponent(p.replace(/^file:\/\//, ""));
  try {
    if (fm.fileExists(p)) candidates.push(fm.readString(p) || "");
  } catch (e) {}
}
const runMatch = candidates.join("\n").match(/RUN[:：]\s*(\d+)/);
const RUN = runMatch ? Number(runMatch[1]) : 0;
const PICK = candidates.some((c => /MODE:PICK(?!ED)/.test(String(c))));
const PICKED = candidates.some((c => String(c).includes("MODE:PICKED")));
const statePath = fm.joinPath(fm.documentsDirectory(), "ig_batch_state.json");
if (RUN === 1 && !PICKED) {
  try {
    if (fm.fileExists(statePath)) fm.remove(statePath);
  } catch (e) {}
}
if (PICK && RUN > 1) {
  let pstate = null;
  try {
    if (fm.fileExists(statePath)) pstate = JSON.parse(fm.readString(statePath));
  } catch (e) {}
  if (!pstate || !pstate.pending || !pstate.pickNames || pstate.pickNext >= pstate.pickNames.length) {
    Script.setShortcutOutput("");
    Script.complete();
    return;
  }
  await exportPickBatch(pstate);
  return;
}
if (RUN > 1 || PICKED) {
  let state = null;
  try {
    if (fm.fileExists(statePath)) state = JSON.parse(fm.readString(statePath));
  } catch (e) {}
  if (state && state.pending) {
    const selText = (candidates.join("\n").match(/SEL[:：]([^\n]*?)(?:\s+RUN[:：]|$)/) || [])[1] || "";
    const nums = selText.split(/[,、\n]/).map((x => parseInt(x.trim(), 10))).filter((n => n > 0));
    const chosen = [];
    for (const n of nums) for (const idx of state.groups[n - 1] || []) chosen.push(state.items[idx]);
    if (chosen.length) {
      state = {
        items: chosen,
        caption: state.caption,
        next: 0,
        dlVideos: state.dlVideos
      };
    } else {
      try {
        fm.remove(statePath);
      } catch (e) {}
      state = null;
    }
  }
  if (!state) {
    try {
      const tfm = FileManager.iCloud();
      const tdir = tfm.joinPath(tfm.documentsDirectory(), TEMP_FOLDER);
      if (tfm.fileExists(tdir)) tfm.remove(tdir);
    } catch (e) {}
    Script.setShortcutOutput("");
    Script.complete();
    return;
  }
  await emitBatch(state);
  return;
}
const IG_RE = /https?:\/\/(?:www\.)?instagram\.com\/(?:stories\/|share\/|s\/|(?:[A-Za-z0-9._]+\/)?(?:p|reel|reels|tv)\/)[^\s"'<>\\]+/;
let input = "";
for (const c of candidates) {
  let s = c.replace(/\\\//g, "/").replace(/&amp;/g, "&");
  try {
    s = decodeURIComponent(s);
  } catch (e) {}
  const m = s.match(IG_RE);
  if (m) {
    input = m[0];
    break;
  }
}
if (!input) {
  const preview = candidates.map((c => c.slice(0, 300))).join("\n---\n");
  throw new Error("InstagramのURLが見つかりません。渡された内容:\n" + preview);
}
if (/instagram\.com\/share\//.test(input)) {
  input = await resolveShareUrl(input);
}
const sLink = input.match(/instagram\.com\/s\/([A-Za-z0-9_\-+\/=]+)/);
let hlMediaId = (input.match(/story_media_id=(\d+)/) || [])[1] || null;
if (sLink) {
  let b = sLink[1].replace(/-/g, "+").replace(/_/g, "/");
  while (b.length % 4) b += "=";
  let decoded = "";
  try {
    decoded = Data.fromBase64String(b).toRawString() || "";
  } catch (e) {}
  const hid = (decoded.match(/highlight:(\d+)/) || [])[1];
  if (!hid) throw new Error("このリンクの形にはまだ対応していません: " + input);
  input = "https://www.instagram.com/stories/highlights/" + hid + "/";
}
const post = input.match(/\/(?:p|reel|reels|tv)\/([A-Za-z0-9_-]+)/);
if (post && !input.includes("/stories/")) {
  const req = new Request("https://www.instagram.com/p/" + post[1] + "/embed/captioned/");
  req.headers = {
    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  };
  let html = "";
  try {
    html = await req.loadString();
  } catch (e) {
    html = "";
  }
  const emb = extractEmbed(html);
  let urls = emb.urls;
  let postTakenAt = null;
  if (!urls.length || emb.isVideo && !emb.hasVideoUrl) {
    try {
      const api = await fetchMediaUrls(emb.mediaId || shortcodeToId(post[1]));
      if (api.urls.length) urls = api.urls;
      if (!emb.caption && api.caption) emb.caption = api.caption;
      if (api.takenAt) postTakenAt = api.takenAt;
      if (!emb.username && api.username) emb.username = api.username;
    } catch (e) {
      if (!urls.length) throw e;
    }
  }
  if (!urls.length) {
    throw new Error("投稿の画像・動画が見つかりません（非公開アカウント、または埋め込み不可の投稿の可能性）");
  }
  const postTs = postTakenAt || idToTime(emb.mediaId || shortcodeToId(post[1]));
  await output(urls.map(((u, k) => ({
    url: u,
    ts: postTs,
    user: emb.username,
    group: String(k),
    thumb: isVideoUrl(u) ? "" : u
  }))), emb.caption, post[1]);
  return;
}
const wv = new WebView;
const storyUser = (input.match(/stories\/([A-Za-z0-9._]+)\//) || [])[1];
const hlId = (input.match(/stories\/highlights\/(\d+)/) || [])[1];
await withTimeout(wv.loadURL(hlId ? "https://www.instagram.com/stories/highlights/" + hlId + "/" : storyUser && storyUser !== "highlights" ? "https://www.instagram.com/stories/" + storyUser + "/" : "https://www.instagram.com/"), 60, "Instagramのページの読み込み");
const loggedIn = await withTimeout(wv.evaluateJavaScript(`document.cookie.includes("ds_user_id")`), 30, "ログインの確認");
if (!loggedIn) {
  if (TEST_MODE) {
    await wv.present(true);
    Script.complete();
    return;
  }
  throw new Error("Scriptable内でInstagramにログインしていません。Scriptableアプリでこのスクリプトを直接実行してログインしてください。");
}
const hl = input.match(/stories\/highlights\/(\d+)/);
const st = input.match(/stories\/([A-Za-z0-9._]+)\/(\d+)?/);
if (!hl && !st) throw new Error("ストーリーのURLではありません: " + input);
if (!hl && st && st[1] === "highlights") throw new Error("ハイライトのIDが読み取れませんでした。受け取ったURL: " + input);
const wantAll = PICK || candidates.some((c => String(c).includes("MODE:ALL")));
const cachePath = fm.joinPath(fm.documentsDirectory(), "igstory_userids.json");
let idCache = {};
try {
  if (fm.fileExists(cachePath)) idCache = JSON.parse(fm.readString(cachePath));
} catch (e) {}
const target = hl ? {
  kind: "highlight",
  id: hl[1],
  all: true,
  mediaId: hlMediaId
} : {
  kind: "story",
  username: st[1],
  storyId: st[2] || null,
  all: wantAll,
  cachedUserId: idCache[st[1]] || null
};
const js = `\n(async () => {\n  try {\n    const t = ${JSON.stringify(target)};\n    const csrf = (document.cookie.match(/csrftoken=([^;]+)/) || [])[1] || "";\n    const h = {\n      "X-IG-App-ID": "${APP_ID}",\n      "X-Requested-With": "XMLHttpRequest",\n      "X-CSRFToken": csrf,\n      "Accept": "application/json",\n    };\n\n    const getJSON = async (path) => {\n      const r = await fetch(path, { headers: h, credentials: "include" });\n      const text = await r.text();\n      if (r.status === 429) {\n        throw new Error("Instagramの回数制限（429）にかかっています。しばらく（30分〜数時間）時間をおいてから試してください。");\n      }\n      try { return JSON.parse(text); }\n      catch (e) {\n        throw new Error("JSONではない応答 (" + r.status + ") " + path + "\\n" + text.slice(0, 200));\n      }\n    };\n\n    const best = arr => (arr || []).slice().sort((a, b) =>\n      ((b.width || 0) * (b.height || 0)) - ((a.width || 0) * (a.height || 0)))[0];\n    const small = arr => {\n      const a = (arr || []).slice().sort((x, y) => (x.width || 0) - (y.width || 0));\n      return a.find(x => (x.width || 0) >= 150) || a[a.length - 1];\n    };\n    const toUrls = i => {\n      const ts = i.taken_at || null;\n      const user = (i.user && i.user.username) || "";\n      const group = String(i.pk || i.id || ts);\n      const out = [];\n      const cands = i.image_versions2 && i.image_versions2.candidates;\n      const img = best(cands);\n      const sm = small(cands);\n      const thumb = sm ? sm.url : "";\n      const vid = best(i.video_versions);\n      if (vid) {\n        if (${STORY_THUMB} && img) out.push({ url: img.url, ts, user, group, thumb });\n        out.push({ url: vid.url, ts, user, group, thumb });\n      } else if (img) {\n        out.push({ url: img.url, ts, user, group, thumb });\n      }\n      return out;\n    };\n\n    let userId = t.cachedUserId;\n    let firstItems = [];\n\n    if (t.storyId) {\n      try {\n        const j = await getJSON("/api/v1/media/" + t.storyId + "/info/");\n        const items = j.items || [];\n        firstItems = items;\n        if (items.length) {\n          if (items[0].user && items[0].user.pk) userId = String(items[0].user.pk);\n          if (!t.all) { completion({ urls: items.flatMap(toUrls), userId }); return; }\n        }\n      } catch (e) {\n        if (String(e).includes("429")) throw e;\n      }\n    }\n\n    let reelId;\n    if (t.kind === "highlight") {\n      reelId = "highlight:" + t.id;\n    } else {\n      if (!userId) {\n        const j = await getJSON("/api/v1/users/web_profile_info/?username=" + encodeURIComponent(t.username));\n        userId = String(j.data.user.id);\n      }\n      reelId = userId;\n    }\n    const trace = [];\n    window.__igTrace = trace;\n    const note = (name, ok, j) => trace.push(name + ": " + (ok ? "OK" : "NG " + ((j && j.status) || "") + " " + ((j && j.message) || "")));\n    let j2 = {};\n    let reel = null;\n    try {\n      j2 = await getJSON("/api/v1/feed/reels_media/?reel_ids=" + encodeURIComponent(reelId));\n      reel = (j2.reels && j2.reels[reelId]) || (j2.reels_media && j2.reels_media[0]) || null;\n      note("reels_media", !!reel, j2);\n    } catch (e) { trace.push("reels_media: 例外 " + String(e).slice(0, 80)); if (String(e).includes("429")) throw e; }\n    if (!reel && t.kind !== "highlight") {\n      try {\n        const j3 = await getJSON("/api/v1/feed/user/" + reelId + "/story/");\n        if (j3.reel && j3.reel.items && j3.reel.items.length) reel = j3.reel;\n        note("feed/story", !!reel, j3);\n      } catch (e) { trace.push("feed/story: 例外 " + String(e).slice(0, 80)); if (String(e).includes("429")) throw e; }\n    }\n    if (!reel && t.kind !== "highlight") {\n      try {\n        const j4 = await getJSON("/api/v1/feed/user/" + reelId + "/reel_media/");\n        if (j4.items && j4.items.length) reel = j4;\n        note("feed/reel_media", !!reel, j4);\n      } catch (e) { trace.push("feed/reel_media: 例外 " + String(e).slice(0, 80)); if (String(e).includes("429")) throw e; }\n    }\n    if (!reel) {\n      const found = [];\n      const seen = {};\n      const wantPk = t.mediaId ? String(t.mediaId) : (t.kind === "story" ? t.storyId : null);\n      let owned = null;\n      const hlKey = t.kind === "highlight" ? "highlight:" + t.id : null;\n      let hlObj = null;\n      const visit = (o, d) => {\n        if (!o || typeof o !== "object" || d > 60) return;\n        if (Array.isArray(o)) { for (const x of o) visit(x, d + 1); return; }\n        if (hlKey && !hlObj && [o.id, o.pk, o.reel_id, o.highlight_id].some(v => v != null && (String(v) === hlKey || String(v) === t.id))\n            && (o.user || o.owner || Array.isArray(o.items))) hlObj = o;\n        if (wantPk && !owned && Array.isArray(o.items) && o.items.some(x => x && String(x.pk) === wantPk)) owned = o;\n        if (o.pk && o.taken_at && (o.image_versions2 || o.video_versions)) {\n          const k = String(o.pk);\n          if (!seen[k]) { seen[k] = 1; found.push(o); }\n          return;\n        }\n        for (const key in o) visit(o[key], d + 1);\n      };\n      for (const s of document.querySelectorAll('script[type="application/json"]')) {\n        const tx = s.textContent || "";\n        if (tx.indexOf("image_versions2") < 0) continue;\n        try { visit(JSON.parse(tx), 0); } catch (e) {}\n      }\n      found.sort((a, b) => a.taken_at - b.taken_at);\n      if (!owned && hlObj && Array.isArray(hlObj.items) && hlObj.items.length) owned = hlObj;\n      if (hlObj) {\n        const hu = hlObj.user || hlObj.owner || {};\n        if (hu.username) window.__igOwner = hu.username;\n        if (hu.pk || hu.id) window.__igOwnerPk = hu.pk || hu.id;\n        trace.push("ハイライト情報: " + (hu.username || "名前なし"));\n      }\n      if (owned) {\n        reel = { items: owned.items.slice().sort((a, b) => a.taken_at - b.taken_at), user: owned.user || owned.owner };\n        trace.push("page(該当の並び): " + reel.items.length + "件");\n      } else if (t.kind === "highlight" && wantPk && !found.some(x => String(x.pk) === wantPk)) {\n        trace.push("page: ハイライトの中身を確認できず（" + found.length + "件は使わない）");\n      } else if (found.length) {\n        reel = { items: found };\n        trace.push("page: " + found.length + "件");\n      }\n    }\n    if (!reel && firstItems.length) { reel = { items: firstItems }; trace.push("1件だけ保存"); }\n    if (!reel) { completion({ error: (t.kind === "highlight" ? "ハイライトの中身を取得できませんでした。" : "ストーリーが見つかりません（期限切れ・非表示・非公開の可能性）") + "\\n" + trace.join(" / ") }); return; }\n    let items = reel.items || [];\n    if (!t.all && t.storyId) {\n      const one = items.filter(i => String(i.pk) === t.storyId);\n      if (one.length) items = one;\n    }\n    let owner = (reel.user && reel.user.username) || (reel.owner && reel.owner.username)\n      || ((items.find(i => i.user && i.user.username) || {}).user || {}).username || window.__igOwner || "";\n    if (!owner) {\n      const pk = ((items.find(i => i.user && i.user.pk) || {}).user || {}).pk\n        || (reel.user && reel.user.pk) || (reel.owner && (reel.owner.pk || reel.owner.id)) || window.__igOwnerPk;\n      if (pk) {\n        try { const ju = await getJSON("/api/v1/users/" + pk + "/info/"); owner = (ju.user && ju.user.username) || ""; } catch (e) {}\n      }\n    }\n    if (!owner && t.kind === "highlight") {\n      const skip = /^(explore|accounts|direct|reels|reel|stories|p|tv|about|legal|developer|web|challenge|emails|privacy|session|your_activity)$/;\n      for (const a of document.querySelectorAll("header a[href], section a[href], a[role='link'][href]")) {\n        const href = a.getAttribute("href") || "";\n        const parts = href.split("?")[0].split("/").filter(Boolean);\n        if (href.charAt(0) === "/" && parts.length === 1 && /^[A-Za-z0-9._]+$/.test(parts[0]) && !skip.test(parts[0])) {\n          owner = parts[0]; trace.push("画面のリンクから: " + owner); break;\n        }\n      }\n    }\n    if (owner) items = items.map(i => (i.user && i.user.username) ? i : Object.assign({}, i, { user: Object.assign({}, i.user, { username: owner }) }));\n    trace.push("アカウント名: " + (owner || "（不明）"));\n    completion({ urls: items.flatMap(toUrls), userId, trace });\n  } catch (e) {\n    completion({ error: String(e) });\n  }\n})();\n"started";\n`;
const result = await withTimeout(wv.evaluateJavaScript(js, true), 120, "ストーリーの一覧の取得");
if (result.error) throw new Error(result.error);
DEBUG_INFO = (result.trace || []).join(" / ");
if (target.username && result.userId && idCache[target.username] !== result.userId) {
  idCache[target.username] = result.userId;
  try {
    fm.writeString(cachePath, JSON.stringify(idCache));
  } catch (e) {}
}
await output(result.urls.map((e => ({
  ...e,
  user: e.user || target.username || ""
}))), "", target.username || "highlight_" + (target.id || ""), true);
async function output(entries, caption, base, dlVideos) {
  const seen = {};
  entries = entries.map((e => ({
    url: normalizeUrl(e.url),
    raw: e.url,
    ts: e.ts || null,
    user: e.user || "",
    group: e.group || "",
    thumb: e.thumb || ""
  }))).filter((e => seen[e.url] ? false : seen[e.url] = 1));
  const df = new DateFormatter;
  df.dateFormat = NAME_DATE_FORMAT;
  const used = {};
  const items = entries.map(((e, i) => {
    let stem = e.ts ? df.string(new Date(e.ts * 1e3)) : (base || "instagram") + "_" + (i + 1);
    if (ACCOUNT_NAME && e.user && e.ts) stem = e.user + "_" + stem;
    stem = stem.replace(/[\\/:*?"<>|]/g, "_");
    used[stem] = (used[stem] || 0) + 1;
    if (used[stem] > 1) stem += "_" + used[stem];
    return {
      name: stem + (isVideoUrl(e.url) ? ".mp4" : ".jpg"),
      url: e.url,
      raw: e.raw,
      ts: e.ts,
      group: e.group || String(i),
      thumb: e.thumb
    };
  }));
  if (PICK && TEST_MODE) {
    const chosen = await pickItems(items);
    if (!chosen.length) {
      Script.complete();
      return;
    }
    await emitBatch({
      items: chosen,
      caption: caption || "",
      next: 0,
      dlVideos: !!dlVideos
    });
    return;
  }
  if (PICK && !TEST_MODE) {
    await exportPickList(items, caption, dlVideos);
    return;
  }
  if (PICK) {
    const chosen = await pickItems(items);
    try {
      if (fm.fileExists(statePath)) fm.remove(statePath);
    } catch (e) {}
    if (chosen.length) {
      prepareTempFolder();
      fm.writeString(statePath, JSON.stringify({
        items: chosen.map((({thumb: thumb, group: group, ...x}) => x)),
        caption: caption || "",
        next: 0,
        dlVideos: !!dlVideos
      }));
    }
    Script.setShortcutOutput(chosen.length ? "OK" : "");
    Script.complete();
    return;
  }
  if (!TEST_MODE) prepareTempFolder();
  await emitBatch({
    items: items,
    caption: caption || "",
    next: 0,
    dlVideos: !!dlVideos
  });
}
function isVideoUrl(u) {
  return /\.mp4(\?|$)/.test(u);
}
function prepareTempFolder() {
  try {
    const tfm = FileManager.iCloud();
    const tdir = tfm.joinPath(tfm.documentsDirectory(), TEMP_FOLDER);
    if (tfm.fileExists(tdir)) tfm.remove(tdir);
    tfm.createDirectory(tdir, true);
  } catch (e) {
    throw new Error("iCloud Driveに一時フォルダを作れませんでした。設定アプリ →［自分の名前］→ iCloud → iCloud Drive をオンにし、Scriptableも許可してください。\n" + e);
  }
}
async function exportPickList(items, caption, dlVideos) {
  const groups = groupItems(items);
  prepareTempFolder();
  const df = new DateFormatter;
  df.dateFormat = "MMdd-HHmm";
  const state = {
    items: items,
    caption: caption || "",
    next: 0,
    dlVideos: !!dlVideos,
    pending: true,
    groups: groups.map((g => g.items.map((it => items.indexOf(it))))),
    pickNames: groups.map(((g, k) => String(k + 1).padStart(3, "0") + "_" + (g.ts ? df.string(new Date(g.ts * 1e3)) : "") + "_" + (g.video ? "動画" : "画像") + ".jpg")),
    pickThumbs: groups.map((g => g.thumb || "")),
    pickVideo: groups.map((g => !!g.video)),
    pickNext: 0
  };
  await exportPickBatch(state);
}
async function exportPickBatch(state) {
  const tfm = FileManager.iCloud();
  const pdir = tfm.joinPath(tfm.joinPath(tfm.documentsDirectory(), TEMP_FOLDER), "pick");
  if (!tfm.fileExists(pdir)) tfm.createDirectory(pdir, true);
  const names = state.pickNames;
  const limit = RUN > 0 ? PICK_BATCH : Infinity;
  const lines = [];
  let k = state.pickNext;
  let done = 0;
  let finished = false;
  const plain = {};
  const plainImage = k2 => {
    const label = state.pickVideo[k2] ? "動画" : "画像";
    if (!plain[label]) plain[label] = placeholderImage(label, "");
    return plain[label];
  };
  const finish = () => {
    if (finished) return;
    finished = true;
    if (RUN === 0) {
      for (;k < names.length; k++) {
        tfm.write(tfm.joinPath(pdir, names[k]), plainImage(k));
        lines.push(names[k] + "|" + TEMP_FOLDER + "/pick/" + names[k]);
      }
    }
    state.pickNext = k;
    fm.writeString(statePath, JSON.stringify(state));
    Script.setShortcutOutput(lines.join("\n"));
    Script.complete();
  };
  const watchdog = Timer.schedule(PICK_SECONDS * 1e3, false, finish);
  for (;k < names.length && done < limit; k++, done++) {
    if (finished) return;
    let data = null;
    const thumb = PICK_THUMBS ? state.pickThumbs[k] : "";
    if (thumb) {
      try {
        const r = new Request(thumb);
        r.timeoutInterval = 10;
        data = await r.load();
      } catch (e) {
        data = null;
      }
      if (finished) return;
    }
    tfm.write(tfm.joinPath(pdir, names[k]), data || plainImage(k));
    lines.push(names[k] + "|" + TEMP_FOLDER + "/pick/" + names[k]);
  }
  watchdog.invalidate();
  finish();
}
function placeholderImage(label, no) {
  const dc = new DrawContext;
  dc.size = new Size(160, 284);
  dc.opaque = true;
  dc.respectScreenScale = false;
  dc.setFillColor(new Color("#222222"));
  dc.fillRect(new Rect(0, 0, 160, 284));
  dc.setTextAlignedCenter();
  dc.setTextColor(Color.white());
  dc.setFont(Font.boldSystemFont(26));
  dc.drawTextInRect("🎬\n" + (no ? no + "\n" : "") + label, new Rect(0, 80, 160, 130));
  return Data.fromJPEG(dc.getImage());
}
function groupItems(items) {
  const groups = [];
  const byKey = {};
  for (const it of items) {
    if (!byKey[it.group]) {
      byKey[it.group] = {
        key: it.group,
        items: [],
        thumb: "",
        ts: it.ts,
        video: false
      };
      groups.push(byKey[it.group]);
    }
    const g = byKey[it.group];
    g.items.push(it);
    if (!g.thumb && it.thumb) g.thumb = it.thumb;
    if (isVideoUrl(it.url)) g.video = true;
  }
  return groups;
}
async function pickItems(items) {
  const groups = groupItems(items);
  const sel = groups.map((() => false));
  let confirmed = false;
  const df = new DateFormatter;
  df.dateFormat = "M/d HH:mm";
  const table = new UITable;
  table.showSeparators = true;
  const render = () => {
    table.removeAllRows();
    const n = sel.filter(Boolean).length;
    const head = new UITableRow;
    head.isHeader = true;
    head.height = 60;
    const ht = head.addText("保存するものを選んでください", n + "件選択中 ／ 左上の「Close」でやめる");
    ht.titleFont = Font.boldSystemFont(17);
    ht.subtitleColor = Color.gray();
    table.addRow(head);
    const ctrl = new UITableRow;
    ctrl.height = 50;
    const all = ctrl.addButton("全部選択");
    all.centerAligned();
    all.onTap = () => {
      sel.fill(true);
      render();
    };
    const none = ctrl.addButton("全部解除");
    none.centerAligned();
    none.onTap = () => {
      sel.fill(false);
      render();
    };
    table.addRow(ctrl);
    const saveRow = () => {
      const r = new UITableRow;
      r.height = 56;
      r.dismissOnSelect = n > 0;
      const t = r.addText(n > 0 ? "選んだ " + n + " 件を保存する" : "保存するものをタップして選んでください");
      t.centerAligned();
      t.titleFont = Font.boldSystemFont(18);
      t.titleColor = n > 0 ? Color.blue() : Color.gray();
      r.onSelect = () => {
        if (n > 0) confirmed = true;
      };
      return r;
    };
    table.addRow(saveRow());
    groups.forEach(((g, k) => {
      const row = new UITableRow;
      row.height = 130;
      row.dismissOnSelect = false;
      if (g.thumb) {
        const im = row.addImageAtURL(g.thumb);
        im.widthWeight = 30;
        im.centerAligned();
      } else {
        const ph = row.addText("🎬");
        ph.widthWeight = 30;
        ph.centerAligned();
        ph.titleFont = Font.systemFont(40);
      }
      const label = k + 1 + "  " + (g.ts ? df.string(new Date(g.ts * 1e3)) : "");
      const tx = row.addText(label, g.video ? "動画" : "画像");
      tx.widthWeight = 55;
      tx.titleFont = Font.semiboldSystemFont(16);
      const mk = row.addText(sel[k] ? "✅" : "⬜️");
      mk.widthWeight = 15;
      mk.centerAligned();
      mk.titleFont = Font.systemFont(26);
      row.onSelect = () => {
        sel[k] = !sel[k];
        render();
      };
      table.addRow(row);
    }));
    if (groups.length > 4) table.addRow(saveRow());
    table.reload();
  };
  render();
  await table.present(false);
  if (!confirmed) return [];
  return groups.filter(((g, k) => sel[k])).flatMap((g => g.items));
}
function normalizeUrl(u) {
  return u.replace(/%([0-9A-Fa-f]{2})/g, ((m, h) => {
    const c = String.fromCharCode(parseInt(h, 16));
    return /[A-Za-z0-9\-_.~\/:=,;!*'()@$]/.test(c) ? c : m;
  }));
}
async function emitBatch(state) {
  const items = state.items;
  const limit = RUN > 0 && !TEST_MODE ? BATCH_SIZE : Infinity;
  let tfm = null, tdir = "";
  if (!TEST_MODE) {
    tfm = FileManager.iCloud();
    tdir = tfm.joinPath(tfm.documentsDirectory(), TEMP_FOLDER);
    if (!tfm.fileExists(tdir)) tfm.createDirectory(tdir, true);
  }
  const lines = [];
  let saved = 0, images = 0;
  const errors = [];
  let i = state.next;
  const sfm = FileManager.local();
  const sPath = sfm.joinPath(sfm.documentsDirectory(), "ig_batch_state.json");
  const saveState = next => {
    try {
      if (next < items.length) sfm.writeString(sPath, JSON.stringify({
        items: items,
        caption: state.caption,
        next: next,
        dlVideos: state.dlVideos
      })); else if (sfm.fileExists(sPath)) sfm.remove(sPath);
    } catch (e) {}
  };
  let finished = false, watchdog = null;
  if (RUN > 0 && !TEST_MODE) {
    watchdog = Timer.schedule(BATCH_SECONDS * 1e3, false, (() => {
      if (finished) return;
      finished = true;
      saveState(i);
      Script.setShortcutOutput(lines.join("\n"));
      Script.complete();
    }));
  }
  for (;i < items.length; i++) {
    if (finished) return;
    const it = items[i];
    const video = isVideoUrl(it.url);
    if (video && !TEST_MODE && !state.dlVideos && !/%/.test(it.url)) {
      lines.push(it.name + "|" + it.url);
      continue;
    }
    const weight = video ? 3 : 1;
    if (images > 0 && images + weight > limit) break;
    images += weight;
    if (video) {
      const tries = [ it.raw || it.url, it.url ].filter(((u, k, a) => a.indexOf(u) === k));
      let ok = false, why = "";
      for (const u of tries) {
        try {
          const r = new Request(u);
          r.timeoutInterval = 70;
          const data = await r.load();
          if (finished) return;
          const vtype = r.response && r.response.mimeType || "";
          const code = r.response && r.response.statusCode || 0;
          if (code >= 400 || vtype && !/^video\//.test(vtype)) {
            let body = "";
            try {
              body = data.toRawString().slice(0, 60);
            } catch (e) {}
            why = "動画ではない応答: " + code + " " + vtype + " " + body;
            continue;
          }
          if (!TEST_MODE) {
            tfm.write(tfm.joinPath(tdir, it.name), data);
            lines.push(it.name + "|" + TEMP_FOLDER + "/" + it.name);
          }
          ok = true;
          break;
        } catch (e) {
          why = String(e);
        }
      }
      if (!ok) {
        errors.push(it.name + ": " + why);
        if (TEST_MODE) {
          try {
            Pasteboard.copy(it.raw || it.url);
          } catch (e) {}
        } else lines.push(it.name + "|" + it.url);
      }
      continue;
    }
    try {
      const r = new Request(it.url);
      r.timeoutInterval = 30;
      const data = await r.load();
      if (finished) return;
      const type = r.response && r.response.mimeType || "";
      if (type && !/^image\//.test(type)) throw new Error("画像ではない応答: " + type);
      if (TEST_MODE) {
        const img = Image.fromData(data);
        if (!img) throw new Error("画像として読み込めませんでした");
        await Photos.save(img);
        saved++;
      } else {
        const out = state.caption ? Data.fromBase64String(embedCaption(data, state.caption)) : data;
        tfm.write(tfm.joinPath(tdir, it.name), out);
        lines.push(it.name + "|" + TEMP_FOLDER + "/" + it.name);
      }
    } catch (err) {
      errors.push(it.name + ": " + err);
    }
  }
  if (finished) return;
  finished = true;
  if (watchdog) watchdog.invalidate();
  saveState(i);
  if (!lines.length && !saved && i >= items.length && state.next === 0) {
    throw new Error("保存できるものがありませんでした: " + errors.join(" / "));
  }
  Script.setShortcutOutput(lines.join("\n"));
  if (TEST_MODE) {
    const videos = items.filter((x => isVideoUrl(x.url))).length;
    const a = new Alert;
    a.title = "画像 " + saved + "枚を保存しました";
    const firstName = items[0] && items[0].name || "";
    a.message = (videos ? "動画 " + videos + "本はショートカットから実行したときに保存されます。\n" : "") + (errors.length ? "\nエラー: " + errors.join("\n") + "\n\n（保存できなかった動画のURLをクリップボードにコピーしました）" : "") + "\n\nファイル名の例: " + firstName + (DEBUG_INFO ? "\n取得の経路: " + DEBUG_INFO : "");
    a.addAction("OK");
    await a.present();
  }
  Script.complete();
}
async function fetchMediaUrls(mediaId) {
  const web = new WebView;
  await web.loadURL("https://www.instagram.com/");
  const ok = await web.evaluateJavaScript(`document.cookie.includes("ds_user_id")`);
  if (!ok) throw new Error("動画の取得にはScriptable内でのInstagramログインが必要です");
  const js = `\n(async () => {\n  try {\n    const csrf = (document.cookie.match(/csrftoken=([^;]+)/) || [])[1] || "";\n    const r = await fetch("/api/v1/media/${mediaId}/info/", {\n      credentials: "include",\n      headers: { "X-IG-App-ID": "${APP_ID}", "X-Requested-With": "XMLHttpRequest", "X-CSRFToken": csrf, "Accept": "application/json" },\n    });\n    if (r.status === 429) { completion({ error: "Instagramの回数制限（429）にかかっています。しばらく時間をおいてください。" }); return; }\n    const j = JSON.parse(await r.text());\n    const item = (j.items || [])[0];\n    if (!item) { completion({ error: "投稿の情報が取れませんでした" }); return; }\n    const nodes = item.carousel_media || [item];\n    const best = arr => (arr || []).slice().sort((a, b) =>\n      ((b.width || 0) * (b.height || 0)) - ((a.width || 0) * (a.height || 0)))[0];\n    const urls = [];\n    for (const n of nodes) {\n      const img = best(n.image_versions2 && n.image_versions2.candidates);\n      if (img) urls.push(img.url);\n      const vid = best(n.video_versions);\n      if (vid) urls.push(vid.url);\n    }\n    completion({ urls, caption: (item.caption && item.caption.text) || "", takenAt: item.taken_at || null, username: (item.user && item.user.username) || "" });\n  } catch (e) {\n    completion({ error: String(e) });\n  }\n})();\n"started";\n`;
  const res = await withTimeout(web.evaluateJavaScript(js, true), 60, "投稿の情報の取得");
  if (res.error) throw new Error(res.error);
  return {
    urls: res.urls || [],
    caption: res.caption || "",
    takenAt: res.takenAt || null,
    username: res.username || ""
  };
}
function shortcodeToId(code) {
  const abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  let id = BigInt(0);
  for (const ch of code.slice(0, 11)) id = id * BigInt(64) + BigInt(abc.indexOf(ch));
  return id.toString();
}
function extractEmbed(html) {
  const t = html.replace(/\\+\//g, "/").replace(/\\+u0025/g, "%").replace(/\\+u0026/g, "&");
  const re = /(display_url|video_url)\\+":\\+"(https:\/\/[^"\\]+)/g;
  const urls = [];
  let hasVideoUrl = false;
  let m;
  while (m = re.exec(t)) {
    if (m[1] === "video_url") hasVideoUrl = true;
    if (!urls.includes(m[2])) urls.push(m[2]);
  }
  const isVideo = /is_video\\+":true/.test(t) || /GraphVideo/.test(t);
  const idm = t.match(/shortcode_media\\+":\{\\+"__typename\\+":\\+"\w+\\+",\\+"id\\+":\\+"(\d+)/);
  let caption = "";
  try {
    const cm = html.match(/"contextJSON":"((?:[^"\\]|\\.)*)"/);
    const ctx = JSON.parse(JSON.parse('"' + cm[1] + '"'));
    const edges = ctx.gql_data.shortcode_media.edge_media_to_caption.edges;
    caption = edges[0] && edges[0].node.text || "";
  } catch (e) {}
  const um = t.match(/owner\\+":\{[^}]*?\\+"username\\+":\\+"([A-Za-z0-9._]+)/) || html.match(/class="UsernameText">([A-Za-z0-9._]+)</) || html.match(/instagram\.com\/([A-Za-z0-9._]+)\/\?utm_source=ig_embed/);
  return {
    urls: urls,
    isVideo: isVideo,
    hasVideoUrl: hasVideoUrl,
    mediaId: idm ? idm[1] : null,
    caption: caption,
    username: um ? um[1] : ""
  };
}
async function resolveShareUrl(url) {
  const target = /instagram\.com\/(?:[A-Za-z0-9._]+\/)?(?:p|reel|reels|tv|stories)\//;
  let found = null;
  const req = new Request(url);
  req.headers = {
    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  };
  req.onRedirect = r => {
    if (!found && target.test(r.url)) {
      found = r.url;
      return null;
    }
    return r;
  };
  let html = "";
  try {
    html = await req.loadString();
  } catch (e) {}
  if (!found) {
    const m = html.match(/<link[^>]+rel="canonical"[^>]+href="([^"]+)"/) || html.match(/property="og:url"[^>]+content="([^"]+)"/) || html.match(/https:\/\/www\.instagram\.com\/(?:[A-Za-z0-9._]+\/)?(?:p|reel|reels|tv)\/[A-Za-z0-9_-]+/);
    if (m) found = (m[1] || m[0]).replace(/&amp;/g, "&");
  }
  if (!found || !target.test(found)) {
    throw new Error("共有リンクを投稿のURLに変換できませんでした: " + url);
  }
  return found;
}
async function withTimeout(promise, sec, label) {
  let timer = null;
  const limit = new Promise(((_, reject) => {
    timer = Timer.schedule(sec * 1e3, false, (() => reject(new Error(label + "が" + sec + "秒たっても終わりませんでした（件数が多すぎてメモリが足りない可能性があります）"))));
  }));
  try {
    return await Promise.race([ promise, limit ]);
  } finally {
    if (timer) timer.invalidate();
  }
}
function idToTime(id) {
  try {
    const ms = (BigInt(String(id)) >> BigInt(23)) + BigInt(1314220021721);
    return Math.floor(Number(ms) / 1e3);
  } catch (e) {
    return null;
  }
}
function embedCaption(data, caption) {
  const b64 = data.toBase64String();
  if (!caption) return b64;
  try {
    const top = Data.fromBase64String(b64.slice(0, 8)).getBytes();
    if (top[0] !== 255 || top[1] !== 216) return b64;
    let pos = 2;
    if (top[2] === 255 && top[3] === 224) pos = 4 + (top[4] << 8 | top[5]);
    const k = Math.ceil(pos / 3) * 3;
    const kChars = k / 3 * 4;
    const head = Data.fromBase64String(b64.slice(0, kChars)).getBytes();
    const utf8 = s => {
      const bin = unescape(encodeURIComponent(s));
      const o = [];
      for (let i = 0; i < bin.length; i++) o.push(bin.charCodeAt(i));
      return o;
    };
    const ascii = s => {
      const o = [];
      for (let i = 0; i < s.length; i++) o.push(s.charCodeAt(i) & 255);
      return o;
    };
    const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    const u16 = n => [ n >> 8 & 255, n & 255 ];
    const u32 = n => [ n >>> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255 ];
    const build = pad => {
      const segs = [];
      const xmp = '<?xpacket begin="\ufeff" id="W5M0MpCehiHzreSzNTczkc9d"?>' + '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">' + '<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">' + '<dc:description><rdf:Alt><rdf:li xml:lang="x-default">' + esc(caption.slice(0, 8e3)) + "</rdf:li></rdf:Alt></dc:description>" + "</rdf:Description></rdf:RDF></x:xmpmeta>" + " ".repeat(pad) + '<?xpacket end="w"?>';
      const xmpBody = ascii("http://ns.adobe.com/xap/1.0/").concat([ 0 ], utf8(xmp));
      segs.push([ 255, 225 ].concat(u16(xmpBody.length + 2), xmpBody));
      let short = caption;
      while (utf8(short).length > 2e3) short = short.slice(0, -1);
      const capBytes = utf8(short);
      let iptc = [ 28, 1, 90 ].concat(u16(3), [ 27, 37, 71 ]).concat([ 28, 2, 0 ], u16(2), [ 0, 4 ]).concat([ 28, 2, 120 ], u16(capBytes.length), capBytes);
      if (iptc.length % 2) iptc.push(0);
      const ps = ascii("Photoshop 3.0").concat([ 0 ], ascii("8BIM"), [ 4, 4, 0, 0 ], u32(iptc.length), iptc);
      segs.push([ 255, 237 ].concat(u16(ps.length + 2), ps));
      return segs;
    };
    const segLen = segs => segs.reduce(((n, sg) => n + sg.length), 0);
    const pad = (3 - (k + segLen(build(0))) % 3) % 3;
    let out = head.slice(0, pos);
    for (const sg of build(pad)) out = out.concat(sg);
    out = out.concat(head.slice(pos));
    return Data.fromBytes(out).toBase64String() + b64.slice(kChars);
  } catch (e) {
    return b64;
  }
}
