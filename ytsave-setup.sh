#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== YouTube保存 セットアップ =="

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
need_pkg curl curl
need_pkg node nodejs
echo "yt-dlp を最新にしています…"
pip install -U -q yt-dlp yt-dlp-ejs || python -c "import yt_dlp, yt_dlp_ejs"

echo "[3/3] スクリプトを配置しています…"
APP="$SK/apps/youtube"
mkdir -p "$APP"
cat > "$APP/ytsave.py" <<'YTSAVE_EOF'
import os, re, sys, glob, time, shutil, threading, subprocess, urllib.request, yt_dlp
from datetime import datetime, timezone, timedelta

HEVC_OFF = os.path.expanduser("~/shortcuts/apps/youtube/hevc_off")
if len(sys.argv) > 1 and sys.argv[1] == "--hevc":
    mode = sys.argv[2] if len(sys.argv) > 2 else ""
    if mode == "off":
        open(HEVC_OFF, "w").close()
    elif mode == "on":
        if os.path.exists(HEVC_OFF):
            os.remove(HEVC_OFF)
    print("HEVC変換：" + ("オフ（2K・4KはVP9のままmp4で保存）" if os.path.exists(HEVC_OFF) else "オン"))
    print("切り替え：ytsave --hevc on / ytsave --hevc off")
    sys.exit(0)
url = sys.argv[1]
VDIR = "/sdcard/Movies/YouTube"
TDIR = "/sdcard/Pictures/YouTube"
WORK = os.path.join(os.environ.get("TMPDIR", "/data/data/com.termux/files/usr/tmp"), "ytsave")
shutil.rmtree(WORK, ignore_errors=True)
os.makedirs(WORK)

def run(cmd, **kw):
    return subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, **kw)

def unique(path):
    base, ext = os.path.splitext(path)
    n = 2
    while os.path.exists(path):
        path = f"{base}_{n}{ext}"; n += 1
    return path

print("━━━━ YouTube保存 ━━━━")
print(url, "\n")

jst = timezone(timedelta(hours=9))
BASE = {
    "noplaylist": True,
    "js_runtimes": {"node": {}},
    "socket_timeout": 30,
    "retries": 30,
    "fragment_retries": 30,
    "extractor_retries": 8,
    "retry_sleep_functions": {k: (lambda n: min(2 * (n + 1), 20)) for k in ("http", "fragment", "extractor")},
}
with yt_dlp.YoutubeDL({**BASE, "quiet": True}) as y:
    info = y.extract_info(url, download=False)
status = info.get("live_status")
if status == "is_upcoming":
    sys.exit("❌ この配信はまだ始まっていません。始まってからもう一度共有してください")
live = status == "is_live" or bool(info.get("is_live"))
ch = info.get("channel") or info.get("uploader") or "YouTube"
ts = info.get("release_timestamp") or info.get("timestamp")
if ts:
    dt = datetime.fromtimestamp(ts, jst).strftime("%Y%m%d_%H%M")
else:
    dt = info.get("upload_date") or datetime.now(jst).strftime("%Y%m%d_%H%M")
for p in (VDIR, TDIR):
    os.makedirs(p, exist_ok=True)
vid = info["id"]
def side(f):
    w, hh = f.get("width") or 0, f.get("height") or 0
    return min(w, hh) if w and hh else hh
h = max((side(f) for f in info.get("formats") or [] if f.get("vcodec") not in (None, "none")), default=0)
is_short = "/shorts/" in url or (info.get("height") or 0) > (info.get("width") or 0)
name = f"{ch}_{dt}"
title = (info.get("title") or "").strip()
if title and not is_short:
    title = re.sub(r"\s+", " ", title)
    while len(title.encode()) > 150:
        title = title[:-1]
    name += "_" + title.strip()
name = re.sub(r'[\\/:*?"<>|\r\n]', "_", name).strip(" .")
print(f"📛 {name}  /  最大 {h}p{'  /  リール' if is_short else ''}{'  /  ライブ配信中' if live else ''}\n")

opts = {**BASE, "paths": {"home": WORK}, "outtmpl": "work.%(ext)s"}
if live:
    print("🔴 配信の最初から録画します。配信が終わるまで続くので、Termuxを閉じずにそのままにしてください\n")
    opts.update({
        "live_from_start": True,
        "format": "bv*[vcodec^=avc1]+ba[ext=m4a]/bv*+ba[ext=m4a]/bv*+ba/b",
        "merge_output_format": "mp4",
    })
elif h > 1080:
    opts.update({
        "format": "bv*[vcodec~='^vp0?9']+ba[ext=m4a]/bv*+ba[ext=m4a]/bv*+ba/b",
        "merge_output_format": "mkv",
    })
else:
    opts.update({
        "format": "bv*[ext=mp4][vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/bv*+ba[ext=m4a]/bv*+ba/b",
        "merge_output_format": "mp4",
    })
lock = live and shutil.which("termux-wake-lock")
if lock:
    run(["termux-wake-lock"])
low = False
def grab(o):
    global low
    if live:
        with yt_dlp.YoutubeDL(o) as y:
            return y.extract_info(url, download=True)
    tries = [o, o, {**o, "format": "bv*[height<=1080][ext=mp4][vcodec^=avc1]+ba[ext=m4a]/bv*[height<=1080]+ba[ext=m4a]/b",
                    "merge_output_format": "mp4"}]
    for i, t in enumerate(tries):
        try:
            with yt_dlp.YoutubeDL(t) as y:
                return y.extract_info(url, download=True)
        except yt_dlp.utils.DownloadError as e:
            if "403" not in str(e) or i == len(tries) - 1:
                raise
            for f in glob.glob(os.path.join(WORK, "work.*")):
                os.remove(f)
            if i + 1 == len(tries) - 1:
                low = True
                print("\n⚠️ 高画質版のダウンロードをYouTubeに拒否されたので、1080pで保存します")
            else:
                print("\n🔁 ダウンロードをYouTubeに拒否されたので、やり直します…")
            time.sleep(3)

cut = False
try:
    r = grab(opts)
    src = r["requested_downloads"][0]["filepath"]
except Exception as e:
    parts = sorted(p for p in glob.glob(os.path.join(WORK, "work.*"))
                   if not p.endswith(".ytdl") and "-Frag" not in p and os.path.getsize(p) > 0)
    if not live or not parts:
        raise
    print(f"\n⚠️ 録画が途中で止まりました：{str(e)[-200:]}")
    print("💾 ここまで録画できた分を保存します…")
    src = os.path.join(WORK, "cut.mp4")
    cmd = ["ffmpeg", "-nostdin", "-v", "error", "-y"]
    for p in parts:
        cmd += ["-i", p]
    for i in range(len(parts)):
        cmd += ["-map", str(i)]
    res = run(cmd + ["-c", "copy", "-movflags", "+faststart", src])
    if res.returncode != 0 or not os.path.exists(src):
        sys.exit("❌ 途中までの分も保存できませんでした: " + res.stderr.strip()[-300:])
    cut = True
finally:
    if lock:
        run(["termux-wake-unlock"])
dst = unique(os.path.join(VDIR, name + ("_中断" if cut else "") + (os.path.splitext(src)[1] if live else ".mp4")))

if h > 1080 and not live and not low:
    rate = "40M" if h >= 2160 else "20M"
    out = os.path.join(WORK, "out.mp4")
    encs = run(["ffmpeg", "-hide_banner", "-encoders"]).stdout
    done = False
    if not os.path.exists(HEVC_OFF) and "hevc_mediacodec" in encs:
        print(f"\n🔄 HEVCに変換中（ハードウェア / {rate}bps）…")
        dur = float(info.get("duration") or 0)
        pr = subprocess.Popen(["ffmpeg", "-nostdin", "-v", "error", "-nostats", "-progress", "pipe:1", "-y", "-i", src,
                               "-c:v", "hevc_mediacodec", "-b:v", rate, "-pix_fmt", "nv12", "-tag:v", "hvc1",
                               "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", out],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        state = {"t": time.time(), "pos": -1.0, "err": ""}
        def watch_out():
            for line in pr.stdout:
                if line.startswith("out_time_us="):
                    try:
                        pos = int(line.split("=", 1)[1]) / 1e6
                    except ValueError:
                        continue
                    if pos > state["pos"]:
                        state["pos"], state["t"] = pos, time.time()
        def watch_err():
            state["err"] = pr.stderr.read()
        ts_ = [threading.Thread(target=watch_out, daemon=True), threading.Thread(target=watch_err, daemon=True)]
        for t_ in ts_:
            t_.start()
        shown = -1
        stalled = False
        while pr.poll() is None:
            time.sleep(1)
            if dur and state["pos"] >= 0:
                pct = min(99, int(state["pos"] * 100 / dur))
                if pct // 10 > shown:
                    shown = pct // 10
                    print(f"   {pct}%")
            if time.time() - state["t"] > 60:
                stalled = True
                pr.kill()
                pr.wait()
        for t_ in ts_:
            t_.join(timeout=5)
        done = not stalled and pr.returncode == 0 and os.path.exists(out) and os.path.getsize(out) > 0
        err = "1分以上進まなかったので中止しました" if stalled else state["err"].strip()[-300:]
        if not done:
            print("⚠️ HEVC変換に失敗：", err)
    if not done:
        print("🔄 VP9のままmp4に変換中…")
        res = run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src,
                   "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", out])
        if res.returncode != 0:
            sys.exit("❌ 変換に失敗しました: " + res.stderr.strip()[-300:])
    shutil.move(out, dst)
else:
    shutil.move(src, dst)

def fetch(kind, path):
    try:
        req = urllib.request.Request(f"https://i.ytimg.com/vi/{vid}/{kind}.jpg",
                                     headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=15) as res, open(path, "wb") as f:
            f.write(res.read())
        return True
    except Exception:
        return False

def dims(path):
    o = run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
             "stream=width,height", "-of", "csv=p=0:s=x", path]).stdout.strip()
    try:
        w, hh = o.split("x"); return int(w), int(hh)
    except Exception:
        return 0, 0

tmp = os.path.join(WORK, "thumb.jpg")
thumb = unique(os.path.join(TDIR, os.path.splitext(os.path.basename(dst))[0] + ".jpg"))
how = None
if is_short:
    if fetch("oardefault", tmp):
        w, hh = dims(tmp)
        if hh > w:
            shutil.move(tmp, thumb); how = f"oardefault {w}x{hh}"
    if not how:
        for k in ("maxresdefault", "sddefault", "hqdefault"):
            if fetch(k, tmp) and run(["ffmpeg", "-v", "error", "-y", "-i", tmp,
                                      "-vf", "crop=ih*9/16:ih", "-q:v", "2", thumb]).returncode == 0:
                how = f"{k} を縦に切り抜き"; break
else:
    for k in ("maxresdefault", "sddefault", "hqdefault"):
        if fetch(k, tmp):
            shutil.move(tmp, thumb); how = k; break

if shutil.which("termux-media-scan"):
    for p in [dst] + ([thumb] if how else []):
        try: run(["termux-media-scan", p], timeout=5)
        except Exception: pass

shutil.rmtree(WORK, ignore_errors=True)
print("\n⚠️ 途中までを保存しました（ファイル名の末尾が _中断）" if cut else "\n✅ 保存完了")
print("🎬", dst)
print(f"🖼 {thumb}  [{how}]" if how else "⚠️ サムネイルは取得できませんでした")
YTSAVE_EOF

cat > "$PREFIX/bin/ytsave" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec python "$HOME/shortcuts/apps/youtube/ytsave.py" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/ytsave"

cat > "$SK/handlers/20-youtube.sh" <<'H_EOF'
#!/data/data/com.termux/files/usr/bin/bash
# match: (youtube\.com|youtu\.be)
. "$HOME/shortcuts/core/lib.sh"
if ytsave "$1"; then
  sk_toast "YouTube保存: 完了"
  sleep 1
  sk_back "$1"
else
  sk_fail "失敗しました（pip install -U yt-dlp yt-dlp-ejs で更新すると直ることがあります）"
fi
H_EOF

echo ""
echo "✅ セットアップ完了。YouTubeアプリの「共有 → Termux」で保存できます。"
echo "・ytsave <URL> でも保存できます"
echo "・2K・4K動画はHEVCに変換して保存します。映像が途切れたり緑の線が入る端末では ytsave --hevc off でオフにできます"
