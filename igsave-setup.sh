#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== Instagram保存 セットアップ =="

SK_CORE_VERSION=2
SK="$HOME/shortcuts"

need_pkg() {
  command -v "$1" >/dev/null 2>&1 && return 0
  if [ -z "$SK_PKG_UPDATED" ]; then pkg update -y || true; SK_PKG_UPDATED=1; fi
  pkg install -y "$2"
}

install_core() {
  mkdir -p "$SK/core" "$SK/handlers" "$SK/apps" "$SK/backup" "$HOME/bin"

  if [ ! -d "$HOME/storage/shared" ]; then
    echo "ストレージへのアクセスを許可してください（ダイアログが出たら「許可」）"
    termux-setup-storage || true
    sleep 3
  fi
  need_pkg termux-toast termux-api

  local cur
  cur=$(cat "$SK/core/version" 2>/dev/null || echo 0)
  if [ "$cur" -le "$SK_CORE_VERSION" ]; then
    cat > "$SK/core/lib.sh" <<'LIB_EOF'
sk_toast() { command -v termux-toast >/dev/null 2>&1 && timeout 5 termux-toast "$1" >/dev/null 2>&1; return 0; }
sk_scan()  { command -v termux-media-scan >/dev/null 2>&1 || return 0; for f in "$@"; do timeout 5 termux-media-scan "$f" >/dev/null 2>&1; done; return 0; }
sk_back()  { timeout 5 am start -a android.intent.action.VIEW -d "$1" >/dev/null 2>&1; return 0; }
sk_fail()  { echo; echo "❌ $1"; read -r -p "Enterで閉じる" _; exit 1; }
LIB_EOF
    cat > "$SK/core/router.sh" <<'ROUTER_EOF'
#!/data/data/com.termux/files/usr/bin/bash
SK="$HOME/shortcuts"
input="$1"
url=$(printf '%s' "$input" | grep -Eo 'https?://[^[:space:]]+' | head -n1)
[ -n "$url" ] || url="$input"
for h in "$SK"/handlers/*.sh; do
  [ -f "$h" ] || continue
  re=$(sed -n 's/^# match: //p' "$h" | head -n1)
  [ -n "$re" ] || continue
  if printf '%s' "$url" | grep -Eq "$re"; then
    exec bash "$h" "$url"
  fi
done
echo "対応していないURLです: $url"
echo "対応しているもの: $(ls "$SK/handlers" 2>/dev/null | sed 's/^[0-9]*-//; s/\.sh$//' | tr '\n' ' ')"
read -r -p "Enterで閉じる" _
ROUTER_EOF
    echo "$SK_CORE_VERSION" > "$SK/core/version"
  fi

  local op="$HOME/bin/termux-url-opener" ts
  ts=$(date +%Y%m%d%H%M%S)
  if [ -f "$op" ] && ! grep -qF '"$SK"/handlers/' "$op"; then
    mv "$op" "$SK/backup/termux-url-opener.$ts"
    echo "以前の termux-url-opener を ~/shortcuts/backup/ に退避しました"
  fi
  if [ -f "$op.bak" ]; then
    mv "$op.bak" "$SK/backup/termux-url-opener.bak.$ts"
  fi
  cp "$SK/core/router.sh" "$op"
  chmod +x "$op"
}

echo "[1/4] 共通部分を準備しています…"
install_core

echo "[2/4] パッケージを準備しています…"
need_pkg node nodejs
need_pkg python python
command -v gallery-dl >/dev/null 2>&1 || pip install -U gallery-dl

echo "[3/4] スクリプトを配置しています…"
APP="$SK/apps/instagram"
mkdir -p "$APP"
cat > "$APP/igsave.js" <<'IGSAVE_EOF'
#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const readline = require('readline');
const { spawnSync } = require('child_process');

const CONF_DIR = path.join(os.homedir(), '.igsave');
const COOKIE_FILE = path.join(CONF_DIR, 'cookie.txt');
const CONFIG = Object.assign({
  SAVE_DIR: '/storage/emulated/0/Pictures/Instagram',
  ALBUM_BY_USER: false,
  NEWEST_FIRST: true,
  STORY_NEWEST_FIRST: false,
  SAVE_THUMB: true,
  POST_TIME_MODE: false,
  INTERVAL_MS: 400,
}, readJson(path.join(CONF_DIR, 'config.json')));

const APP_ID = '936619743392459';
const UA = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';

function readJson(p) {
  try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch (_) { return {}; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const pad = (n, l = 2) => String(n).padStart(l, '0');
function stamp(sec) {
  const d = new Date(sec * 1000);
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}_${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`;
}
function exifDate(d) {
  return `${d.getFullYear()}:${pad(d.getMonth() + 1)}:${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}
function hasCmd(cmd) {
  return spawnSync('sh', ['-c', `command -v ${cmd}`], { stdio: 'ignore' }).status === 0;
}
function shortcodeToId(code) {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  let id = 0n;
  for (const c of code.slice(0, 11)) id = id * 64n + BigInt(abc.indexOf(c));
  return id.toString();
}

function ask(q) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  return new Promise((r) => rl.question(q, (a) => { rl.close(); r(a.trim()); }));
}
async function login() {
  console.log('InstagramのCookieを貼り付けてください（Firefox＋Cookie-Editorの「Export → Header String」がおすすめ。sessionid だけでも動きます）');
  let v = (await ask('Cookie: ')).trim();
  if (!/sessionid=/.test(v) || !/;/.test(v)) v = v.replace(/^.*sessionid=/, '').replace(/;.*$/, '').trim();
  if (!v) throw new Error('Cookie が空です');
  fs.mkdirSync(CONF_DIR, { recursive: true });
  fs.writeFileSync(COOKIE_FILE, v + '\n', { mode: 0o600 });
  console.log('保存しました');
}
function cookieHeader() {
  let v;
  try { v = fs.readFileSync(COOKIE_FILE, 'utf8').trim(); } catch (_) { return null; }
  if (!v) return null;
  const jar = new Map();
  if (/sessionid=/.test(v) && /;/.test(v)) {
    for (const part of v.split(';')) {
      const i = part.indexOf('=');
      if (i > 0) jar.set(part.slice(0, i).trim(), part.slice(i + 1).trim());
    }
  } else {
    jar.set('sessionid', v.replace(/^.*sessionid=/, '').replace(/;.*$/, ''));
  }
  const sid = jar.get('sessionid');
  if (!sid) return null;
  const uid = decodeURIComponent(sid).split(':')[0];
  if (!jar.has('ds_user_id') && /^\d+$/.test(uid)) jar.set('ds_user_id', uid);
  if (jar.has('csrftoken')) CSRF = CSRF || jar.get('csrftoken');
  else if (CSRF) jar.set('csrftoken', CSRF);
  return [...jar].map(([k, x]) => `${k}=${x}`).join('; ');
}
let CSRF = null;
function keepCookies(res) {
  const list = typeof res.headers.getSetCookie === 'function' ? res.headers.getSetCookie() : [];
  if (!list.length) return;
  const cur = cookieHeader();
  if (!cur) return;
  const jar = new Map(cur.split(';').map((x) => { const i = x.indexOf('='); return [x.slice(0, i).trim(), x.slice(i + 1).trim()]; }));
  let changed = false;
  for (const sc of list) {
    const first = sc.split(';')[0];
    const i = first.indexOf('=');
    if (i <= 0) continue;
    const k = first.slice(0, i).trim();
    const v = first.slice(i + 1).trim();
    if (!v || v === '""' || /max-age=0|expires=thu, 01[ -]jan[ -]1970/i.test(sc)) continue;
    if (jar.get(k) !== v) { jar.set(k, v); changed = true; }
  }
  if (!changed) return;
  if (jar.has('csrftoken')) CSRF = jar.get('csrftoken');
  try { fs.writeFileSync(COOKIE_FILE, [...jar].map(([k, x]) => `${k}=${x}`).join('; ') + '\n', { mode: 0o600 }); } catch (_) {}
}
async function prepareCsrf() {
  cookieHeader();
  if (CSRF) return;
  try {
    const res = await fetch('https://www.instagram.com/', { headers: { 'User-Agent': UA, Cookie: cookieHeader() || '', Accept: 'text/html' } });
    keepCookies(res);
    const sc = typeof res.headers.getSetCookie === 'function' ? res.headers.getSetCookie().join('; ') : (res.headers.get('set-cookie') || '');
    const html = await res.text();
    const m = sc.match(/csrftoken=([^;,\s]+)/) || html.match(/"csrf_token":"([^"]+)"/);
    if (m) CSRF = m[1];
  } catch (_) {}
}

function headers() {
  const h = {
    'User-Agent': UA,
    'X-IG-App-ID': APP_ID,
    'X-Requested-With': 'XMLHttpRequest',
    'X-ASBD-ID': '129477',
    'X-IG-WWW-Claim': '0',
    'Accept': 'application/json',
    'Accept-Language': 'ja-JP,ja;q=0.9',
    'Sec-Fetch-Site': 'same-origin',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Dest': 'empty',
    'Referer': 'https://www.instagram.com/',
  };
  if (CSRF) h['X-CSRFToken'] = CSRF;
  const c = cookieHeader();
  if (c) h.Cookie = c;
  return h;
}
async function api(p) {
  const res = await fetch('https://www.instagram.com' + p, { headers: headers(), redirect: 'manual' });
  keepCookies(res);
  const text = await res.text();
  if (res.status === 429) throw new Error('Instagramの回数制限（429）にかかっています。30分〜数時間おいてから試してください');
  if (res.status >= 300 && res.status < 400) {
    const loc = res.headers.get('location') || '';
    if (/challenge|checkpoint|suspended/.test(loc)) throw new Error('Instagramから本人確認を求められています。ブラウザでInstagramを開いて確認を済ませてください');
    throw new Error(`ログインが無効です（${res.status} → ${loc.slice(0, 60)}）。igsave --login で登録し直してください`);
  }
  if (res.status === 401 || res.status === 403) {
    throw new Error(`ログインが無効です（${res.status}）。igsave --login で登録し直してください`);
  }
  let json;
  try { json = JSON.parse(text); } catch (_) {
    throw new Error(`想定外の応答です（${res.status}）。sessionid が切れている可能性があります`);
  }
  if (json.require_login) throw new Error('ログインが必要です。igsave --login で sessionid を登録してください');
  if (!res.ok) throw new Error(json.message || `取得に失敗しました（${res.status}）`);
  return json;
}

const CDN = /^https?:\/\/[^/]*(cdninstagram\.com|fbcdn\.net)\//;
function isMp4(buf) {
  return buf.length > 12 && buf.subarray(4, 8).toString('latin1') === 'ftyp';
}
function brokenVideo(file) {
  if (!/\.mp4$/.test(file)) return false;
  try {
    const fd = fs.openSync(file, 'r');
    const b = Buffer.alloc(12);
    fs.readSync(fd, b, 0, 12, 0);
    fs.closeSync(fd);
    return !isMp4(b);
  } catch (_) { return false; }
}
async function fixDirect(items) {
  for (const it of items) {
    if (it.direct || !it.id) continue;
    try {
      const j = await api(`/api/v1/media/${String(it.id).split('_')[0]}/info/`);
      const m = j.items && j.items[0];
      const f = m && flatten(m)[0];
      if (f) { it.url = f.url; it.video = f.video; it.direct = true; }
    } catch (_) {}
    await sleep(2000 + Math.random() * 2000);
  }
  return items;
}
function galleryDl(url) {
  const jar = {};
  for (const x of (cookieHeader() || '').split(';')) {
    const i = x.indexOf('=');
    if (i > 0) jar[x.slice(0, i).trim()] = x.slice(i + 1).trim();
  }
  const r = spawnSync('gallery-dl', ['-j', '-o', 'extractor.instagram.videos=true', '-o', `extractor.instagram.cookies=${JSON.stringify(jar)}`, url],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  const lastErr = () => (r.stderr || '').split('\n').map((x) => x.trim()).filter(Boolean).pop() || `gallery-dl が失敗しました（${r.status}）`;
  let list;
  try { list = JSON.parse(r.stdout); } catch (_) { throw new Error(lastErr()); }
  const files = (Array.isArray(list) ? list : []).filter((m) => Array.isArray(m) && m[0] === 3 && m[1]);
  if (!files.length && r.stderr && r.stderr.trim()) throw new Error(lastErr());
  return files.map((m) => {
    const k = m[2] || {};
    const d = k.date ? String(k.date) : '';
    const t = d ? Date.parse(/Z$|[+-]\d\d:?\d\d$/.test(d) ? d : d.replace(' ', 'T') + 'Z') / 1000 : 0;
    let u = String(m[1]).replace(/^ytdl:/, '');
    if (!CDN.test(u)) u = k.video_url || k.display_url || u;
    return {
      url: u,
      id: k.media_id || k.id || k.pk,
      direct: CDN.test(u),
      video: k.extension === 'mp4' || !!k.video_url,
      takenAt: Number.isFinite(t) ? t : 0,
      part: '',
      owner: k.username || (k.owner && k.owner.username) || (k.user && k.user.username),
    };
  });
}

function bestUrl(node) {
  if (node.video_versions && node.video_versions.length) {
    return [...node.video_versions].sort((a, b) => (b.width * b.height || 0) - (a.width * a.height || 0))[0].url;
  }
  const c = [...((node.image_versions2 && node.image_versions2.candidates) || [])].sort((a, b) => (b.width || 0) - (a.width || 0));
  return c.length ? c[0].url : null;
}
function flatten(m, thumb) {
  const kids = m.carousel_media && m.carousel_media.length ? m.carousel_media : [m];
  return kids.flatMap((k, idx) => {
    const part = kids.length > 1 ? `_${pad(idx + 1)}` : '';
    const video = !!(k.video_versions && k.video_versions.length);
    const takenAt = m.taken_at || k.taken_at;
    const out = [{ url: bestUrl(k), part, suffix: '', video, takenAt }];
    if (thumb && video) {
      const c = [...((k.image_versions2 && k.image_versions2.candidates) || [])].sort((a, b) => (b.width || 0) - (a.width || 0));
      if (c.length) out.push({ url: c[0].url, part, suffix: '_thumb', video: false, takenAt });
    }
    return out;
  }).filter((e) => e.url);
}

function clipboard() {
  if (!hasCmd('termux-clipboard-get')) return '';
  const r = spawnSync('termux-clipboard-get', { encoding: 'utf8' });
  return (r.stdout || '').trim();
}
async function resolve(input, all) {
  const urlMatch = input.match(/https?:\/\/\S+/);
  if (!urlMatch) {
    const u = input.replace(/^@/, '');
    if (/^[\w.]+$/.test(u)) return { type: 'story', user: u, all: true };
    throw new Error('InstagramのURLが見つかりません');
  }
  let url = new URL(urlMatch[0]);
  if (/^\/share\//.test(url.pathname)) {
    const res = await fetch(url, { headers: headers(), redirect: 'follow' });
    url = new URL(res.url);
  }
  const p = url.pathname;
  let m = p.match(/^\/s\/([^/?]+)/);
  if (m) {
    const dec = Buffer.from(decodeURIComponent(m[1]), 'base64').toString();
    const hm = dec.match(/highlight:(\d+)/);
    if (hm) {
      const smi = url.searchParams.get('story_media_id');
      return { type: 'highlight', id: hm[1], pk: smi ? smi.split('_')[0] : null, all };
    }
  }
  m = p.match(/^\/stories\/highlights\/(\d+)\/?(\d+)?/);
  if (m) return { type: 'highlight', id: m[1], pk: m[2], all };
  m = p.match(/^\/stories\/([^/]+)\/?(\d+)?/);
  if (m) return { type: 'story', user: m[1], pk: m[2], all: all || !m[2] };
  m = p.match(/\/(?:p|reel|reels|tv)\/([A-Za-z0-9_-]+)/);
  if (m) return { type: 'post', code: m[1] };
  throw new Error('対応していないURLです: ' + url.href);
}

async function collect(r) {
  if (r.type === 'post') {
    const j = await api(`/api/v1/media/${shortcodeToId(r.code)}/info/`);
    const m = j.items && j.items[0];
    if (!m) throw new Error('投稿が見つかりません');
    return { owner: (m.user && m.user.username) || 'instagram', entries: flatten(m, CONFIG.SAVE_THUMB) };
  }
  let single = null;
  if (r.pk) {
    try {
      const j = await api(`/api/v1/media/${r.pk}/info/`);
      single = j.items && j.items[0];
    } catch (e) {
      console.log('（1件取得に失敗、一覧から探します: ' + e.message + '）');
    }
    if (single && !r.all) {
      return { owner: (single.user && single.user.username) || r.user, entries: flatten(single) };
    }
  }

  const uname = (single && single.user && single.user.username) || r.user;
  const target = r.type === 'highlight'
    ? `https://www.instagram.com/stories/highlights/${r.id}/`
    : uname ? `https://www.instagram.com/stories/${encodeURIComponent(uname)}/` : null;
  const what = r.type === 'highlight' ? 'ハイライト' : 'ストーリー一覧';
  let items = [];
  let why = '';
  if (!target) why = 'ユーザー名が分かりません';
  else if (!hasCmd('gallery-dl')) why = 'gallery-dl が入っていません（bash igsave-setup.sh を実行し直してください）';
  else {
    try { items = await fixDirect(galleryDl(target)); } catch (e) { why = e.message; }
  }
  if (!items.length) {
    if (single) {
      console.log(`（${what}を取得できなかったので、共有した1件だけ保存します${why ? ': ' + why : ''}）`);
      return { owner: (single.user && single.user.username) || r.user, entries: flatten(single) };
    }
    throw new Error(`${what}を取得できませんでした${why ? ': ' + why : '（期限切れの可能性）'}`);
  }
  return { owner: items[0].owner || uname || 'highlight', entries: items };
}

function extOf(type, url, video) {
  const t = (type || '').toLowerCase();
  if (t.includes('mp4')) return 'mp4';
  if (t.includes('jpeg')) return 'jpg';
  if (t.includes('webp')) return 'webp';
  if (t.includes('heic')) return 'heic';
  if (t.includes('png')) return 'png';
  const m = url.split('?')[0].match(/\.(\w{3,4})$/);
  return m ? m[1] : video ? 'mp4' : 'jpg';
}

function addExifDate(buf, date) {
  if (buf[0] !== 0xff || buf[1] !== 0xd8) return buf;
  const s = exifDate(date) + '\0';
  const tiff = Buffer.alloc(96);
  tiff.set([0x4d, 0x4d, 0x00, 0x2a, 0, 0, 0, 8]);
  tiff.writeUInt16BE(2, 8);
  tiff.writeUInt16BE(0x0132, 10); tiff.writeUInt16BE(2, 12); tiff.writeUInt32BE(20, 14); tiff.writeUInt32BE(38, 18);
  tiff.writeUInt16BE(0x8769, 22); tiff.writeUInt16BE(4, 24); tiff.writeUInt32BE(1, 26); tiff.writeUInt32BE(58, 30);
  tiff.writeUInt32BE(0, 34);
  tiff.write(s, 38, 'latin1');
  tiff.writeUInt16BE(1, 58);
  tiff.writeUInt16BE(0x9003, 60); tiff.writeUInt16BE(2, 62); tiff.writeUInt32BE(20, 64); tiff.writeUInt32BE(76, 68);
  tiff.writeUInt32BE(0, 72);
  tiff.write(s, 76, 'latin1');
  const head = Buffer.from([0x45, 0x78, 0x69, 0x66, 0, 0]);
  const segLen = 2 + head.length + tiff.length;
  const app1 = Buffer.concat([Buffer.from([0xff, 0xe1, segLen >> 8, segLen & 0xff]), head, tiff]);
  return Buffer.concat([buf.subarray(0, 2), app1, buf.subarray(2)]);
}

function writeVideoWithDate(buf, out, date) {
  const tmp = out + '.tmp.mp4';
  fs.writeFileSync(tmp, buf);
  const r = spawnSync('ffmpeg', ['-y', '-loglevel', 'error', '-i', tmp, '-map', '0', '-c', 'copy',
    '-metadata', `creation_time=${date.toISOString()}`, out], { stdio: 'inherit' });
  if (r.status === 0) fs.unlinkSync(tmp);
  else fs.renameSync(tmp, out);
}

let scanCmd;
function mediaScan(file) {
  if (scanCmd === undefined) scanCmd = hasCmd('termux-media-scan') ? 'termux-media-scan' : hasCmd('am') ? 'am' : null;
  if (scanCmd === 'termux-media-scan') {
    spawnSync('termux-media-scan', [file], { stdio: 'ignore' });
  } else if (scanCmd === 'am') {
    spawnSync('am', ['broadcast', '--user', '0', '-a', 'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
      '-d', 'file://' + encodeURI(file)], { stdio: 'ignore' });
  }
}

async function download(url) {
  let last;
  for (let t = 0; t < 4; t++) {
    if (t) await sleep(2000 * t);
    try {
      const res = await fetch(url, { headers: { 'User-Agent': UA, Referer: 'https://www.instagram.com/' }, signal: AbortSignal.timeout(120000) });
      if (!res.ok) throw new Error(`ダウンロード失敗（${res.status}）`);
      return { buf: Buffer.from(await res.arrayBuffer()), type: res.headers.get('content-type') };
    } catch (e) {
      last = e;
      if (/（4\d\d）/.test(e.message)) break;
    }
  }
  const code = last && last.cause && (last.cause.code || last.cause.message);
  throw new Error(`${last ? last.message : 'ダウンロード失敗'}${code ? '（' + code + '）' : ''}`);
}

async function main() {
  const args = process.argv.slice(2);
  if (args.includes('--login')) return login();
  if (!cookieHeader()) {
    console.log('まだ sessionid が登録されていません');
    await login();
  }
  const all = args.includes('--all');
  const input = args.filter((a) => !a.startsWith('--')).join(' ').trim() || clipboard();
  if (!input) throw new Error('URLを指定するか、クリップボードにURLをコピーしてください');

  await prepareCsrf();
  const r = await resolve(input, all);
  if (args.includes('--ask') && (r.type === 'story' || r.type === 'highlight') && r.pk && !r.all && process.stdin.isTTY) {
    console.log(r.type === 'highlight' ? 'ハイライトの保存方法を選んでください' : 'ストーリーの保存方法を選んでください');
    console.log('  1: 共有したものだけ');
    console.log('  2: 全部');
    const a = await ask('番号（Enterで1）: ');
    if (a === '2') r.all = true;
  }
  console.log('取得中…');
  const { owner, entries } = await collect(r);
  if (!entries.length) throw new Error('保存できるメディアがありません');

  const saveDir = CONFIG.ALBUM_BY_USER
    ? path.join(CONFIG.SAVE_DIR, String(owner).replace(/[\\/:*?"<>|]/g, '_'))
    : CONFIG.SAVE_DIR;
  fs.mkdirSync(saveDir, { recursive: true });
  const ffmpeg = CONFIG.POST_TIME_MODE && hasCmd('ffmpeg');
  const story = r.type === 'story' || r.type === 'highlight';
  const dir = (story ? CONFIG.STORY_NEWEST_FIRST : CONFIG.NEWEST_FIRST) ? -1 : 1;
  const list = entries
    .map((e, i) => ({ ...e, i }))
    .sort((a, b) => ((a.takenAt || 0) - (b.takenAt || 0)) * dir || a.i - b.i);

  const saved = [];
  const failed = [];
  const done = [];
  const base = Math.floor(Date.now() / 1000) - list.length;
  for (let n = 0; n < list.length; n++) {
    const e = list[n];
    const guess = `${owner}_${e.takenAt ? stamp(e.takenAt) : 'unknown'}${e.part}${e.suffix || ''}.${extOf(null, e.url, e.video)}`;
    if (brokenVideo(path.join(saveDir, guess))) fs.unlinkSync(path.join(saveDir, guess));
    if (fs.existsSync(path.join(saveDir, guess))) {
      done.push({ out: path.join(saveDir, guess), n });
      console.log(`[${n + 1}/${list.length}] 保存済みのためスキップ: ${guess}`);
      continue;
    }
    let got;
    try {
      got = await download(e.url);
    } catch (err) {
      failed.push(n + 1);
      console.log(`[${n + 1}/${list.length}] 失敗: ${err.message} ${String(e.url).slice(0, 40)}`);
      continue;
    }
    const { buf, type } = got;
    if (e.video && !isMp4(buf)) {
      failed.push(n + 1);
      console.log(`[${n + 1}/${list.length}] 失敗: 動画ではないデータが返ってきました（${type || '不明'}） ${String(e.url).slice(0, 40)}`);
      continue;
    }
    const name = `${owner}_${e.takenAt ? stamp(e.takenAt) : 'unknown'}${e.part}${e.suffix || ''}.${extOf(type, e.url, e.video)}`;
    const out = path.join(saveDir, name);
    if (brokenVideo(out)) fs.unlinkSync(out);
    if (fs.existsSync(out)) {
      done.push({ out, n });
      console.log(`[${n + 1}/${list.length}] 保存済みのためスキップ: ${name}`);
      continue;
    }
    const date = e.takenAt ? new Date((e.takenAt - e.i) * 1000) : new Date();
    if (CONFIG.POST_TIME_MODE && !e.video) {
      fs.writeFileSync(out, addExifDate(buf, date));
    } else if (CONFIG.POST_TIME_MODE && e.video && ffmpeg) {
      writeVideoWithDate(buf, out, date);
    } else {
      fs.writeFileSync(out, buf);
    }
    if (CONFIG.POST_TIME_MODE) fs.utimesSync(out, date, date);
    saved.push(out);
    done.push({ out, n });
    console.log(`[${n + 1}/${list.length}] 保存: ${name}`);
    await sleep(CONFIG.INTERVAL_MS);
  }
  for (const d of done) {
    if (!CONFIG.POST_TIME_MODE && list.length > 1) {
      const t = new Date((base + d.n) * 1000);
      try { fs.utimesSync(d.out, t, t); } catch (_) {}
    }
    if (saved.includes(d.out) || (!CONFIG.POST_TIME_MODE && list.length > 1)) mediaScan(d.out);
  }
  console.log(`完了: ${saved.length}件 → ${saveDir}`);
  if (failed.length) throw new Error(`${failed.length}件を保存できませんでした（${failed.join(', ')}件目）。もう一度実行すると、残りだけ保存します`);
}

const wakeLock = hasCmd('termux-wake-lock') && !process.argv.includes('--login');
if (wakeLock) spawnSync('termux-wake-lock', { stdio: 'ignore' });

main().catch((err) => {
  console.error('エラー: ' + (err && err.message ? err.message : err));
  process.exitCode = 1;
}).finally(() => {
  if (wakeLock) spawnSync('termux-wake-unlock', { stdio: 'ignore' });
});
IGSAVE_EOF
chmod +x "$APP/igsave.js"
rm -rf "$HOME/igsave"

cat > "$PREFIX/bin/igsave" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec node "$HOME/shortcuts/apps/instagram/igsave.js" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/igsave"

cat > "$SK/handlers/10-instagram.sh" <<'H_EOF'
#!/data/data/com.termux/files/usr/bin/bash
# match: instagram\.com
. "$HOME/shortcuts/core/lib.sh"
mode=1
if ! command -v igsave >/dev/null 2>&1; then
  mode=2
elif command -v igcard >/dev/null 2>&1 && ! printf '%s' "$1" | grep -Eq 'instagram\.com/(stories|s)/'; then
  echo "━━━━ Instagram ━━━━"
  echo "  1: 保存（画像・動画）"
  echo "  2: 画像化（投稿をカード画像に）"
  echo "  3: 両方"
  read -r -p "番号（Enterで1）: " mode
fi
case "$mode" in
  2)
    if igcard "$1"; then sk_toast "Instagram画像化: 完了"; sleep 1; else sk_fail "画像化に失敗しました（非公開の投稿はログインが必要です: igsave --login）"; fi
    ;;
  3)
    igsave "$1" --ask || sk_fail "保存に失敗しました（ログイン切れなら igsave --login）"
    if igcard "$1"; then sk_toast "Instagram保存＋画像化: 完了"; sleep 1; else sk_fail "画像化に失敗しました"; fi
    ;;
  *)
    if igsave "$1" --ask; then sk_toast "Instagram保存: 完了"; sleep 1; else sk_fail "保存に失敗しました（ログイン切れなら igsave --login）"; fi
    ;;
esac
H_EOF

if [ -s "$HOME/.igsave/cookie.txt" ]; then
  echo "[4/4] sessionid は登録済みです（登録し直す場合は igsave --login）"
else
  echo "[4/4] Instagramのログイン情報（sessionid）を登録します"
  igsave --login
fi

echo ""
echo "セットアップ完了！"
echo "・Instagramアプリで「共有 → Termux」を選ぶと保存されます"
echo "・igsave <URL> / igsave（クリップボードのURL）/ igsave <ストーリーURL> --all"
