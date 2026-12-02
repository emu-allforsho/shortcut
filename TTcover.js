// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: pink; icon-glyph: image;

const TIMEOUT_SEC = 25;

const input = String(
  args.shortcutParameter ||
  (args.urls && args.urls[0]) ||
  (args.plainTexts && args.plainTexts[0]) ||
  ""
).trim();

if (!/^https?:\/\/([a-z]+\.)?tiktok\.com\//.test(input)) {
  throw new Error("TikTokのURLが渡されていません: " + input.slice(0, 200));
}

const wv = new WebView();
const req = new Request(input);
req.headers = {
  "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36",
  "Accept-Language": "ja,en;q=0.8"
};

let cover = "";
try {
  await wv.loadRequest(req);
} catch (e) {}

const findJs = `
(() => {
  try {
    const el = document.getElementById("__UNIVERSAL_DATA_FOR_REHYDRATION__");
    if (el) {
      const j = JSON.parse(el.textContent);
      const v = j.__DEFAULT_SCOPE__["webapp.video-detail"].itemInfo.itemStruct.video;
      const u = v.cover || v.dynamicCover || "";
      if (u) return u;
    }
  } catch (e) {}
  const h = document.documentElement ? document.documentElement.innerHTML : "";
  const m = h.match(/"cover":"(https[^"]+)"/) || h.match(/"dynamicCover":"(https[^"]+)"/);
  return m ? m[1] : "";
})()
`;

const start = Date.now();
while ((Date.now() - start) / 1000 < TIMEOUT_SEC) {
  try {
    cover = String(await wv.evaluateJavaScript(findJs) || "");
  } catch (e) {
    cover = "";
  }
  if (cover) break;
  await sleep(1000);
}

cover = cover
  .replace(/\\u002F/gi, "/")
  .replace(/\\u0026/gi, "&")
  .replace(/\\\//g, "/");

Script.setShortcutOutput(cover);
Script.complete();

function sleep(ms) {
  return new Promise(resolve => Timer.schedule(ms, false, resolve));
}
