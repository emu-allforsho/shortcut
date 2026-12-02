#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== X保存 セットアップ =="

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

echo "[1/3] 共通部分を準備しています…"
install_core

echo "[2/3] パッケージを準備しています…"
need_pkg node nodejs

echo "[3/3] スクリプトを配置しています…"
APP="$SK/apps/x"
mkdir -p "$APP"
cat > "$APP/xsave.js" <<'XSAVE_EOF'
#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawnSync } = require('child_process');

const CONF_DIR = path.join(os.homedir(), '.xsave');
const CONFIG = Object.assign({
  SAVE_DIR: '/storage/emulated/0/Pictures/X',
  ALBUM_BY_USER: false,
  INTERVAL_MS: 300,
}, readJson(path.join(CONF_DIR, 'config.json')));

const UA = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';
const HOST_RE = /^https?:\/\/([a-z0-9-]+\.)?(x|twitter|fxtwitter|vxtwitter|fixupx|fixvx)\.com\//i;

function readJson(p) {
  try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch (_) { return {}; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const pad = (n, l = 2) => String(n).padStart(l, '0');
function stamp(ms) {
  const d = new Date(ms + 9 * 3600 * 1000);
  return `${d.getUTCFullYear()}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}_${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}`;
}
function hasCmd(cmd) {
  return spawnSync('sh', ['-c', `command -v ${cmd}`], { stdio: 'ignore' }).status === 0;
}
function clipboard() {
  if (!hasCmd('termux-clipboard-get')) return '';
  const r = spawnSync('termux-clipboard-get', { encoding: 'utf8' });
  return (r.stdout || '').trim();
}

async function getJson(url) {
  try {
    const res = await fetch(url, { headers: { 'User-Agent': UA, Accept: 'application/json' }, signal: AbortSignal.timeout(20000) });
    if (!res.ok) return null;
    return await res.json();
  } catch (_) {
    return null;
  }
}

function orig(u) {
  const clean = u.split('?')[0];
  const m = clean.match(/^(https:\/\/pbs\.twimg\.com\/media\/[^.]+)\.(jpe?g|png|webp)$/i);
  if (!m) return u;
  const fmt = m[2].toLowerCase() === 'jpeg' ? 'jpg' : m[2].toLowerCase();
  return `${m[1]}?format=${fmt}&name=orig`;
}
function bestMp4(variants) {
  const v = (variants || []).filter((x) => x.content_type === 'video/mp4').sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0))[0];
  return v ? v.url : null;
}

async function fromSyndication(id) {
  const token = ((Number(id) / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, '');
  const j = await getJson(`https://cdn.syndication.twimg.com/tweet-result?id=${id}&lang=ja&token=${token}`);
  if (!j || j.__typename === 'TweetTombstone' || !j.user) return null;
  const media = (j.mediaDetails || []).map((m) => {
    if (m.type === 'photo') return { url: orig(m.media_url_https), video: false };
    const u = bestMp4(m.video_info && m.video_info.variants);
    return u ? { url: u, video: true } : null;
  }).filter(Boolean);
  return { user: j.user.screen_name, time: Date.parse(j.created_at), media };
}

async function fromFx(id) {
  const j = await getJson(`https://api.fxtwitter.com/status/${id}`);
  const t = j && j.tweet;
  if (!t || !t.author) return null;
  const media = ((t.media && t.media.all) || []).map((m) => (
    m.type === 'photo' ? { url: orig(m.url), video: false } : { url: m.url, video: true }
  )).filter((m) => m.url);
  return { user: t.author.screen_name, time: (t.created_timestamp || 0) * 1000, media };
}

async function fromVx(id) {
  const j = await getJson(`https://api.vxtwitter.com/Twitter/status/${id}`);
  if (!j || !j.user_screen_name) return null;
  const media = (j.media_extended || []).map((m) => (
    m.type === 'image' ? { url: orig(m.url), video: false } : { url: m.url, video: true }
  )).filter((m) => m.url);
  return { user: j.user_screen_name, time: (j.date_epoch || 0) * 1000, media };
}

async function tweetId(input) {
  const m = input.match(/https?:\/\/\S+/);
  if (!m) {
    if (/^\d{5,}$/.test(input)) return input;
    throw new Error('XのURLが見つかりません');
  }
  let url = m[0];
  if (/^https?:\/\/t\.co\//i.test(url)) {
    const res = await fetch(url, { headers: { 'User-Agent': UA }, redirect: 'follow' });
    url = res.url;
  }
  if (!HOST_RE.test(url)) throw new Error('XのURLではありません: ' + url);
  const id = url.match(/\/status(?:es)?\/(\d+)/);
  if (!id) throw new Error('ポストのURLではありません: ' + url);
  return id[1];
}

async function lookup(id) {
  let found = null;
  for (const src of [fromSyndication, fromFx, fromVx]) {
    const r = await src(id);
    if (!r) continue;
    if (r.media.length) return r;
    found = found || r;
  }
  if (found) throw new Error('このポストには保存できる画像・動画がありません');
  throw new Error('ポストを取得できませんでした（削除・鍵アカウント・センシティブ設定の可能性）');
}

function extOf(type, url, video) {
  const t = (type || '').toLowerCase();
  if (t.includes('mp4')) return 'mp4';
  if (t.includes('jpeg')) return 'jpg';
  if (t.includes('png')) return 'png';
  if (t.includes('webp')) return 'webp';
  if (t.includes('gif')) return 'gif';
  const f = url.match(/[?&]format=(\w+)/);
  if (f) return f[1];
  const m = url.split('?')[0].match(/\.(\w{3,4})$/);
  return m ? m[1] : video ? 'mp4' : 'jpg';
}

async function download(url) {
  const res = await fetch(url, { headers: { 'User-Agent': UA, Referer: 'https://x.com/' } });
  if (!res.ok) throw new Error(`ダウンロード失敗（${res.status}）`);
  return { buf: Buffer.from(await res.arrayBuffer()), type: res.headers.get('content-type') };
}

function mediaScan(file) {
  if (hasCmd('termux-media-scan')) spawnSync('termux-media-scan', [file], { stdio: 'ignore', timeout: 5000 });
}

async function main() {
  const input = process.argv.slice(2).join(' ').trim() || clipboard();
  if (!input) throw new Error('URLを指定するか、クリップボードにURLをコピーしてください');
  const id = await tweetId(input);
  console.log('取得中…');
  const { user, time, media } = await lookup(id);
  const owner = String(user || 'X').replace(/[\\/:*?"<>|]/g, '_');
  const saveDir = CONFIG.ALBUM_BY_USER ? path.join(CONFIG.SAVE_DIR, owner) : CONFIG.SAVE_DIR;
  fs.mkdirSync(saveDir, { recursive: true });
  const when = time ? stamp(time) : 'unknown';
  let saved = 0;
  for (let i = 0; i < media.length; i++) {
    const e = media[i];
    const { buf, type } = await download(e.url);
    const name = `${owner}_${when}${media.length > 1 ? `_${pad(i + 1)}` : ''}.${extOf(type, e.url, e.video)}`;
    const out = path.join(saveDir, name);
    if (fs.existsSync(out)) {
      console.log(`[${i + 1}/${media.length}] 保存済みのためスキップ: ${name}`);
      continue;
    }
    fs.writeFileSync(out, buf);
    mediaScan(out);
    saved++;
    console.log(`[${i + 1}/${media.length}] 保存: ${name}`);
    await sleep(CONFIG.INTERVAL_MS);
  }
  console.log(`完了: ${saved}件 → ${saveDir}`);
}

const wakeLock = hasCmd('termux-wake-lock');
if (wakeLock) spawnSync('termux-wake-lock', { stdio: 'ignore' });

main().catch((err) => {
  console.error('エラー: ' + (err && err.message ? err.message : err));
  process.exitCode = 1;
}).finally(() => {
  if (wakeLock) spawnSync('termux-wake-unlock', { stdio: 'ignore' });
});
XSAVE_EOF
chmod +x "$APP/xsave.js"

cat > "$PREFIX/bin/xsave" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec node "$HOME/shortcuts/apps/x/xsave.js" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/xsave"

cat > "$SK/handlers/30-x.sh" <<'H_EOF'
#!/data/data/com.termux/files/usr/bin/bash
# match: ^https?://([a-z0-9-]+\.)?(x|twitter|fxtwitter|vxtwitter|fixupx|fixvx)\.com/
. "$HOME/shortcuts/core/lib.sh"
if xsave "$1"; then
  sk_toast "X保存: 完了"
  sleep 1
  sk_back "$1"
else
  sk_fail "保存に失敗しました（削除・鍵アカウント・センシティブ設定のポストは取得できません）"
fi
H_EOF

echo ""
echo "✅ セットアップ完了。Xアプリの「共有 → Termux」で保存できます。"
echo "・xsave <URL> / xsave（クリップボードのURL）でも保存できます"
