#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== TikTok保存 セットアップ =="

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
need_pkg python python
need_pkg ffmpeg ffmpeg
python -c "import yt_dlp" 2>/dev/null || pip install -U yt-dlp

echo "[3/3] スクリプトを配置しています…"
APP="$SK/apps/tiktok"
mkdir -p "$APP"
cat > "$APP/tiksave.py" <<'TIKSAVE_EOF'
import os, re, sys, shutil, subprocess, urllib.request, yt_dlp
from datetime import datetime, timezone, timedelta
from yt_dlp.networking import Request

VDIR = "/sdcard/Movies/TikTok"
PDIR = "/sdcard/Pictures/TikTok"
WORK = os.path.join(os.environ.get("TMPDIR", "/data/data/com.termux/files/usr/tmp"), "tiksave")
UA = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36"
JST = timezone(timedelta(hours=9))

def safe(s):
    return re.sub(r'[\\/:*?"<>|\r\n]', "_", str(s)).strip(" .") or "TikTok"

def resolve(url):
    if not re.match(r"https?://(vm|vt)\.tiktok\.com/|https?://(www\.)?tiktok\.com/t/", url):
        return url
    req = urllib.request.Request(url, headers={"User-Agent": "facebookexternalhit/1.1"})
    with urllib.request.urlopen(req, timeout=20) as res:
        return res.geturl()

def scan(paths):
    if not shutil.which("termux-media-scan"):
        return
    for p in paths:
        try:
            subprocess.run(["termux-media-scan", p], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        except Exception:
            pass

def stamp(ts):
    t = int(ts or 0)
    return datetime.fromtimestamp(t, JST).strftime("%Y%m%d_%H%M%S") if t else datetime.now(JST).strftime("%Y%m%d_%H%M%S")

def web_data(ydl, url, vid):
    try:
        ie = ydl.get_info_extractor("TikTok")
        data, status = ie._extract_web_data_and_status(url, vid, fatal=False)
        return data or {}, status
    except Exception as e:
        print("⚠️ ページ情報の取得に失敗:", e)
        return {}, -1

def pick(urls):
    urls = [u for u in urls or [] if u]
    for u in urls:
        if "jpeg" in u or ".jpg" in u:
            return u
    return urls[0] if urls else None

def ext_of(ctype, url):
    c = (ctype or "").lower()
    for k, e in (("jpeg", "jpg"), ("png", "png"), ("webp", "webp"), ("heic", "heic")):
        if k in c:
            return e
    m = re.search(r"\.(jpe?g|png|webp|heic)(?:[?~]|$)", url)
    return ("jpg" if m.group(1).startswith("jp") else m.group(1)) if m else "jpg"

def save_photos(ydl, data):
    user = safe((data.get("author") or {}).get("uniqueId") or "TikTok")
    base = f"{user}_{stamp(data.get('createTime'))}"
    images = (data.get("imagePost") or {}).get("images") or []
    urls = [pick((i.get("imageURL") or {}).get("urlList")) for i in images]
    urls = [u for u in urls if u]
    if not urls:
        sys.exit("❌ 画像が見つかりませんでした")
    out_dir = PDIR
    os.makedirs(out_dir, exist_ok=True)
    print(f"📛 {base}  /  写真 {len(urls)}枚\n")
    saved = []
    for n, u in enumerate(urls, 1):
        suffix = f"_{n:02d}" if len(urls) > 1 else ""
        res = ydl.urlopen(Request(u, headers={"User-Agent": UA, "Referer": "https://www.tiktok.com/"}))
        body = res.read()
        dst = os.path.join(out_dir, f"{base}{suffix}.{ext_of(res.headers.get('Content-Type'), u)}")
        if os.path.exists(dst):
            print(f"[{n}/{len(urls)}] 保存済みのためスキップ: {os.path.basename(dst)}")
            continue
        with open(dst, "wb") as f:
            f.write(body)
        saved.append(dst)
        print(f"[{n}/{len(urls)}] 保存: {os.path.basename(dst)}")
    scan(saved)
    print(f"\n✅ 保存完了: {len(saved)}件 → {out_dir}")

def save_video(url):
    with yt_dlp.YoutubeDL({"quiet": True}) as y:
        info = y.extract_info(url, download=False)
    user = safe(info.get("uploader") or info.get("channel") or "TikTok")
    base = f"{user}_{stamp(info.get('timestamp'))}"
    out_dir = VDIR
    os.makedirs(out_dir, exist_ok=True)
    dst = os.path.join(out_dir, base + ".mp4")
    print(f"📛 {base}  /  動画 {info.get('height') or '?'}p\n")
    if os.path.exists(dst):
        print("保存済みのためスキップ:", dst)
        thumb, how = save_thumb(info, base)
        if thumb and how != "保存済み":
            scan([thumb])
            print(f"🖼 {thumb}  [{how}]")
        return
    opts = {
        "paths": {"home": WORK}, "outtmpl": "work.%(ext)s",
        "format": "b[ext=mp4]/bv*+ba/b", "merge_output_format": "mp4",
        "http_headers": {"Referer": "https://www.tiktok.com/"},
    }
    with yt_dlp.YoutubeDL(opts) as y:
        r = y.process_ie_result(info, download=True)
    src = r["requested_downloads"][0]["filepath"]
    shutil.move(src, dst)
    thumb, how = save_thumb(info, base)
    scan([dst] + ([thumb] if thumb else []))
    print("\n✅ 保存完了")
    print("🎬", dst)
    print(f"🖼 {thumb}  [{how}]" if thumb else "⚠️ サムネイルは取得できませんでした")

def save_thumb(info, base):
    order = {"cover": 0, "originCover": 1, "thumbnail": 2, "origin_cover": 1}
    cands = sorted((t for t in info.get("thumbnails") or [] if t.get("url") and t.get("id") in order),
                   key=lambda t: order[t["id"]])
    if not cands and info.get("thumbnail"):
        cands = [{"id": "thumbnail", "url": info["thumbnail"]}]
    out_dir = PDIR
    os.makedirs(out_dir, exist_ok=True)
    jpg = os.path.join(out_dir, base + ".jpg")
    if os.path.exists(jpg):
        return jpg, "保存済み"
    with yt_dlp.YoutubeDL({"quiet": True, "no_warnings": True}) as y:
        for t in cands:
            try:
                res = y.urlopen(Request(t["url"], headers={"User-Agent": UA, "Referer": "https://www.tiktok.com/"}))
                body = res.read()
            except Exception:
                continue
            if not body:
                continue
            if body[:3] == b"\xff\xd8\xff":
                with open(jpg, "wb") as f:
                    f.write(body)
                return jpg, t["id"]
            raw = os.path.join(WORK, "thumb." + ext_of(res.headers.get("Content-Type"), t["url"]))
            with open(raw, "wb") as f:
                f.write(body)
            if subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", raw, "-frames:v", "1", "-q:v", "2", jpg],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0 and os.path.exists(jpg):
                return jpg, t["id"] + " をjpgに変換"
    return None, None

def main():
    arg = " ".join(sys.argv[1:]).strip()
    m = re.search(r"https?://\S+", arg)
    if not m:
        sys.exit("❌ TikTokのURLが見つかりません")
    print("━━━━ TikTok保存 ━━━━")
    url = resolve(m.group(0))
    print(url, "\n")
    m = re.search(r"tiktok\.com/(?:@([\w.-]*)/)?(video|photo)/(\d+)", url)
    if not m:
        sys.exit("❌ 投稿のURLではありません: " + url)
    user, kind, vid = m.groups()
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    page = f"https://www.tiktok.com/@{user or '_'}/video/{vid}"
    try:
        with yt_dlp.YoutubeDL({"quiet": True, "no_warnings": True}) as ydl:
            data, status = web_data(ydl, page, vid)
            if (data.get("imagePost") or {}).get("images"):
                save_photos(ydl, data)
                return
        if kind == "photo":
            msg = {10216: "非公開の投稿です", 10222: "非公開アカウントです", 10204: "このIPからは見られない投稿です"}
            sys.exit("❌ 写真投稿を取得できませんでした" + (f"（{msg[status]}）" if status in msg else ""))
        save_video(page)
    finally:
        shutil.rmtree(WORK, ignore_errors=True)

main()
TIKSAVE_EOF

cat > "$PREFIX/bin/tiksave" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec python "$HOME/shortcuts/apps/tiktok/tiksave.py" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/tiksave"

cat > "$SK/handlers/40-tiktok.sh" <<'H_EOF'
#!/data/data/com.termux/files/usr/bin/bash
# match: ^https?://([a-z0-9-]+\.)?tiktok\.com/
. "$HOME/shortcuts/core/lib.sh"
if tiksave "$1"; then
  sk_toast "TikTok保存: 完了"
  sleep 1
  sk_back "$1"
else
  sk_fail "失敗しました（pip install -U yt-dlp で更新すると直ることがあります）"
fi
H_EOF

echo ""
echo "✅ セットアップ完了。TikTokアプリの「共有 → Termux」で保存できます。"
echo "・tiksave <URL> でも保存できます"
