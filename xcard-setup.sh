#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== X画像化 セットアップ =="

SK_CORE_VERSION=3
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
sk_toast() { command -v termux-toast >/dev/null 2>&1 || return 0; timeout 20 termux-toast "$1" >/dev/null 2>&1; return 0; }
sk_scan()  { command -v termux-media-scan >/dev/null 2>&1 || return 0; [ $# -gt 0 ] && timeout 60 termux-media-scan "$@" >/dev/null 2>&1; return 0; }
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
need_pkg python python
need_pkg curl curl
if ! python -c "import PIL" 2>/dev/null; then
  if [ -z "$SK_PKG_UPDATED" ]; then pkg update -y || true; SK_PKG_UPDATED=1; fi
  pkg install -y python-pillow || pip install -U pillow
fi

echo "[3/4] フォントを確認しています…"
APP="$SK/apps/x"
mkdir -p "$APP/fonts"
if ls /system/fonts/NotoSansCJK*.tt[fc] /system/fonts/NotoSansJP*.otf /system/fonts/NotoSansCJK*.otf >/dev/null 2>&1; then
  echo "端末の日本語フォントを使います"
elif ls "$APP"/fonts/*.ttf "$SK"/apps/instagram/fonts/*.ttf >/dev/null 2>&1; then
  echo "ダウンロード済みのフォントを使います"
else
  echo "日本語フォントをダウンロードしています（約10MB）…"
  curl -fL -o "$APP/fonts/NotoSansJP.ttf" "https://github.com/google/fonts/raw/main/ofl/notosansjp/NotoSansJP%5Bwght%5D.ttf" || { rm -f "$APP/fonts/NotoSansJP.ttf"; echo "フォントのダウンロードに失敗しました。端末のフォントで試します"; }
fi

echo "[4/4] スクリプトを配置しています…"
cat > "$APP/xcard.py" <<'XCARD_EOF'
import os, re, sys, io, json, math, glob, html, shutil, subprocess, urllib.request, urllib.parse, urllib.error
from datetime import datetime, timezone, timedelta
from PIL import Image, ImageChops, ImageDraw, ImageFont, PngImagePlugin, features

HOME = os.path.expanduser("~")
CONF_DIR = os.path.join(HOME, ".xsave")
CACHE = os.path.join(HOME, ".cache", "xcard")
FONT_DIR = os.path.join(HOME, "shortcuts", "apps", "x", "fonts")
IG_FONT_DIR = os.path.join(HOME, "shortcuts", "apps", "instagram", "fonts")


def read_json(p):
    try:
        with open(p, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


CONFIG = {
    "SAVE_DIR": "/storage/emulated/0/Pictures/X",
    "THEME": "light",
    "SCALE": 4,
    "WIDTH": 402,
    "SHOW_STATS": True,
    "SHOW_QUOTE": True,
    "FULL_MEDIA": True,
    "NAME_BY": "id",
    "THREAD": True,
    "THREAD_MAX": 25,
    "THREAD_ANY": True,
    "TEXT_SIZE": 0.93,
    "LINK_CARD": True,
    "FORMAT": "jpg",
    "JPEG_QUALITY": 95,
    "FONT": "",
    "FONT_BOLD": "",
    "LATIN_FONT": "",
    "LATIN_FONT_BOLD": "",
    "WEIGHT": 400,
    "WEIGHT_BOLD": 700,
    "EMOJI_FONT": "",
}
CONFIG.update(read_json(os.path.join(CONF_DIR, "card.json")))

UA = "XPostImage/1.0 (Termux)"
BROWSER_UA = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36"
TWEMOJI = "https://cdn.jsdelivr.net/gh/jdecked/twemoji@15.1.0/assets/72x72/{}.png"
JST = timezone(timedelta(hours=9))
SOFTWARE = "xcard"

THEMES = {
    "light": dict(bg="#ffffff", text="#0f1419", sub="#536471", line="#eff3f4", link="#1d9bf0", noimg="#f7f9f9"),
    "dark": dict(bg="#000000", text="#e7e9ea", sub="#71767b", line="#2f3336", link="#1d9bf0", noimg="#16181c"),
}

URL_RE = re.compile(r"(?:x|twitter|fxtwitter|vxtwitter|fixupx|fixvx)\.com/([^/?#\s]+)/status(?:es)?/(\d+)", re.I)


class Fail(Exception):
    pass


def http(url, headers=None, timeout=20):
    h = {"User-Agent": BROWSER_UA}
    h.update(headers or {})
    req = urllib.request.Request(url, headers=h)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.status, r.geturl(), r.read()


def get_json(url, headers=None):
    try:
        _, _, b = http(url, headers)
        return json.loads(b.decode("utf-8", "replace")), None
    except urllib.error.HTTPError as e:
        try:
            j = json.loads(e.read().decode("utf-8", "replace"))
            return j, j.get("message") or f"HTTP {e.code}"
        except Exception:
            return None, f"HTTP {e.code}"
    except Exception as e:
        return None, str(e)


def from_fx(screen, tid):
    j, err = get_json(f"https://api.fxtwitter.com/{screen or 'i'}/status/{tid}", {"User-Agent": UA})
    t = (j or {}).get("tweet")
    if not t or not t.get("author"):
        return None, (j or {}).get("message") or err or "不明なエラー"
    return t, None


def b36(x):
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    ip = math.floor(x)
    fr = x - ip
    delta = max(0.5 * (math.nextafter(x, math.inf) - x), math.nextafter(0.0, 1.0))
    out = []
    if fr >= delta:
        while True:
            fr *= 36
            delta *= 36
            d = int(fr)
            out.append(d)
            fr -= d
            if fr > 0.5 or (fr == 0.5 and (d & 1)):
                if fr + delta > 1:
                    while True:
                        if not out:
                            ip += 1
                            break
                        if out[-1] + 1 < 36:
                            out[-1] += 1
                            break
                        out.pop()
                    break
            if fr < delta:
                break
    ip = int(ip)
    s = ""
    while ip:
        s = digits[ip % 36] + s
        ip //= 36
    s = s or "0"
    return s + ("." + "".join(digits[d] for d in out) if out else "")


def syn_user(u):
    vt = (u.get("verified_type") or "").lower()
    return {
        "name": u.get("name") or "",
        "screen_name": u.get("screen_name") or "",
        "avatar_url": u.get("profile_image_url_https"),
        "verification": {"verified": bool(u.get("is_blue_verified") or u.get("verified") or vt), "type": "business" if vt == "business" else "government" if vt == "government" else "individual"},
    }


def syn_tweet(j):
    if not j or j.get("__typename") == "TweetTombstone" or not j.get("user"):
        return None
    text = j.get("text") or ""
    rng = j.get("display_text_range")
    if isinstance(rng, list) and len(rng) == 2:
        text = text[rng[0]:rng[1]] if rng[0] else text[:rng[1]]
    for u in ((j.get("entities") or {}).get("urls") or []):
        if u.get("url") and u.get("expanded_url"):
            text = text.replace(u["url"], u["expanded_url"])
    for m in ((j.get("entities") or {}).get("media") or []):
        if m.get("url"):
            text = text.replace(m["url"], "")
    media = []
    for m in j.get("mediaDetails") or []:
        oi = m.get("original_info") or {}
        if m.get("type") == "photo":
            media.append({"type": "photo", "url": m.get("media_url_https"), "width": oi.get("width"), "height": oi.get("height")})
        else:
            media.append({"type": m.get("type") or "video", "thumbnail_url": m.get("media_url_https"), "width": oi.get("width"), "height": oi.get("height")})
    try:
        ts = int(datetime.fromisoformat(j["created_at"].replace("Z", "+00:00")).timestamp())
    except Exception:
        ts = None
    return {
        "id": j.get("id_str"),
        "text": html.unescape(text).strip(),
        "author": syn_user(j["user"]),
        "created_timestamp": ts,
        "replies": j.get("conversation_count"),
        "likes": j.get("favorite_count"),
        "media": {"all": media},
        "quote": syn_tweet(j.get("quoted_tweet")) if j.get("quoted_tweet") else None,
        "replying_to": j.get("in_reply_to_screen_name"),
        "replying_to_status": j.get("in_reply_to_status_id_str"),
    }


def from_syndication(tid):
    token = re.sub(r"(0+|\.)", "", b36(int(tid) / 1e15 * math.pi))
    j, err = get_json(f"https://cdn.syndication.twimg.com/tweet-result?id={tid}&lang=ja&token={token}")
    t = syn_tweet(j)
    return (t, None) if t else (None, err or "取得できませんでした")


def fetch_tweet(screen, tid):
    t, err = from_fx(screen, tid)
    if t:
        return t
    t, err2 = from_syndication(tid)
    if t:
        return t
    raise Fail("ポストを取得できませんでした：" + (err or err2 or "不明なエラー") + "（削除・鍵アカウント・センシティブ設定の可能性）")


def parent_of(tw):
    rt = tw.get("replying_to")
    pid = tw.get("replying_to_status") or (isinstance(rt, dict) and (rt.get("status") or rt.get("post"))) or None
    pname = rt if isinstance(rt, str) else (rt.get("screen_name") if isinstance(rt, dict) else "") or ""
    return (str(pid), pname) if pid else None


def fetch_chain(user, tid):
    t = fetch_tweet(user, tid)
    chain = [t]
    if not CONFIG["THREAD"]:
        return chain
    me = ((t.get("author") or {}).get("screen_name") or user).lower()
    cur = t
    while len(chain) < int(CONFIG["THREAD_MAX"]):
        p = parent_of(cur)
        if not p:
            break
        pid, pname = p
        if not CONFIG["THREAD_ANY"] and pname and pname.lower() != me:
            break
        try:
            pt = fetch_tweet(pname or ("i" if CONFIG["THREAD_ANY"] else me), pid)
        except Exception:
            break
        if not pt.get("author"):
            break
        if not CONFIG["THREAD_ANY"] and str(pt["author"].get("screen_name")).lower() != me:
            break
        chain.insert(0, pt)
        cur = pt
        print(f"  スレッドをさかのぼり中…（{len(chain)}件）")
    return chain


IMG_CACHE = {}


def load_image(url):
    if not url:
        return None
    if url in IMG_CACHE:
        return IMG_CACHE[url]
    im = None
    try:
        _, _, b = http(url, {"Referer": "https://x.com/"})
        im = Image.open(io.BytesIO(b))
        im.load()
        im = im.convert("RGBA")
    except Exception:
        im = None
    IMG_CACHE[url] = im
    return im


def large_img(url):
    if url and re.search(r"pbs\.twimg\.com/media/[^?]+\.\w+", url):
        return url.split("?")[0] + "?name=large"
    if url and re.search(r"pbs\.twimg\.com/media/[^?.]+\?", url) and "format=" in url:
        return re.sub(r"name=\w+", "name=large", url) if "name=" in url else url + "&name=large"
    return url


def avatar_url(a):
    u = a and (a.get("avatar_url") or a.get("profile_image_url"))
    return re.sub(r"_(normal|bigger|mini|200x200)\.", "_400x400.", u) if u else None


def media_list(tw):
    md = tw.get("media") or {}
    if isinstance(md.get("all"), list) and md["all"]:
        return md["all"]
    return (md.get("photos") or []) + (md.get("videos") or [])


def is_verified(a):
    return bool(a and (a.get("verified") or (a.get("verification") or {}).get("verified")))


def badge_color(a):
    ty = ((a or {}).get("verification") or {}).get("type")
    return "#e2b719" if ty == "business" else "#829aab" if ty == "government" else "#1d9bf0"


def fmt(n):
    if n is None or n == "":
        return ""
    n = float(n)
    f = lambda v, u: (str(int(v)) if v >= 10 else f"{math.floor(v * 10) / 10:g}") + u
    if n >= 1e8:
        return f(n / 1e8, "億")
    if n >= 1e4:
        return f(n / 1e4, "万")
    return str(int(n))


def jst(ts):
    return datetime.fromtimestamp(ts, JST) if ts else datetime.now(JST)


def short_date(ts):
    return jst(ts).strftime("%Y/%m/%d")


def jp_date(ts):
    d = jst(ts)
    return f"{d.hour}:{d.minute:02d} · {d.strftime('%Y/%m/%d')}"


def cut(s, n):
    s = re.sub(r"\s+", " ", str(s or "")).strip()
    return s[:n - 1] + "…" if len(s) > n else s


def is_x_url(u):
    return re.match(r"^https?://(www\.|mobile\.)?(x|twitter)\.com/", u, re.I) is not None


def get_meta(doc, keys):
    tags = re.findall(r"<meta\b[^>]*>", doc, re.I)
    for key in keys:
        for tag in tags:
            k = re.search(r"\b(?:property|name)\s*=\s*[\"']([^\"']+)[\"']", tag, re.I)
            if not k or k.group(1).lower() != key:
                continue
            c = re.search(r"\bcontent\s*=\s*\"([^\"]*)\"", tag, re.I) or re.search(r"\bcontent\s*=\s*'([^']*)'", tag, re.I)
            if c and c.group(1).strip():
                return html.unescape(c.group(1)).strip()
    return ""


def link_card(tw):
    text = tw.get("text") or ""
    if not CONFIG["LINK_CARD"] or not text or tw.get("quote") or media_list(tw):
        return None
    urls = [u for u in re.findall(r"https?://[^\s<]+", text) if not is_x_url(u)]
    if not urls:
        return None
    url = urls[-1]
    try:
        _, final, b = http(url, {"User-Agent": "Twitterbot/1.0", "Accept-Language": "ja,en;q=0.8"}, timeout=10)
        doc = b[:600000].decode("utf-8", "replace")
    except Exception:
        return None
    title = get_meta(doc, ["og:title", "twitter:title"])
    if not title:
        m = re.search(r"<title[^>]*>([^<]*)</title>", doc, re.I)
        title = html.unescape(m.group(1)).strip() if m else ""
    if not title:
        return None
    desc = get_meta(doc, ["og:description", "twitter:description", "description"])
    img = get_meta(doc, ["og:image", "og:image:url", "twitter:image", "twitter:image:src"])
    origin = (re.match(r"^https?://[^/?#]+", url) or [""])[0]
    if img.startswith("//"):
        img = "https:" + img
    elif img.startswith("/"):
        img = origin + img
    kind = get_meta(doc, ["twitter:card"])
    domain = re.sub(r"^https?://(www\.)?", "", origin)
    pic = load_image(img) if img else None
    t = text.rstrip()
    body = t[:-len(url)].rstrip() if t.endswith(url) else text
    return {"big": bool(pic) and kind != "summary", "img": pic, "title": title, "desc": desc, "domain": domain, "text": body}


def strip_reply_mentions(tw, text):
    if not text or not (tw.get("replying_to") or tw.get("replying_to_status")):
        return text
    return re.sub(r"^(?:\s*@\w+)+\s*", "", text, flags=re.A)


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


def tokens(d):
    out, cmd, k, i = [], None, 0, 0
    num_re = re.compile(r"-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")
    while i < len(d):
        ch = d[i]
        if ch.isalpha() and ch not in "eE":
            out.append(ch)
            cmd, k = ch, 0
            i += 1
            continue
        if ch in " ,\t\r\n":
            i += 1
            continue
        if cmd in ("A", "a") and k % 7 in (3, 4) and ch in "01":
            out.append(ch)
            k += 1
            i += 1
            continue
        m = num_re.match(d, i)
        if not m:
            i += 1
            continue
        out.append(m.group(0))
        k += 1
        i = m.end()
    return out


def arc_points(x1, y1, rx, ry, phi, fa, fs, x2, y2):
    if rx == 0 or ry == 0:
        return [(x2, y2)]
    cp, sp = math.cos(math.radians(phi)), math.sin(math.radians(phi))
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = cp * dx + sp * dy, -sp * dx + cp * dy
    rx, ry = abs(rx), abs(ry)
    lam = (x1p ** 2) / (rx ** 2) + (y1p ** 2) / (ry ** 2)
    if lam > 1:
        rx, ry = rx * math.sqrt(lam), ry * math.sqrt(lam)
    num_ = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
    den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
    co = math.sqrt(max(0, num_ / den)) if den else 0
    if fa == fs:
        co = -co
    cxp, cyp = co * rx * y1p / ry, -co * ry * x1p / rx
    cx, cy = cp * cxp - sp * cyp + (x1 + x2) / 2, sp * cxp + cp * cyp + (y1 + y2) / 2

    def ang(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a

    t1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not fs and dt > 0:
        dt -= 2 * math.pi
    elif fs and dt < 0:
        dt += 2 * math.pi
    n = max(8, int(abs(dt) * 12))
    pts = []
    for i in range(1, n + 1):
        t = t1 + dt * i / n
        x, y = rx * math.cos(t), ry * math.sin(t)
        pts.append((cp * x - sp * y + cx, sp * x + cp * y + cy))
    return pts


def parse_path(d):
    t = tokens(d)
    i, cmd = 0, None
    x = y = sx = sy = 0.0
    subs, cur, last = [], None, None

    def nums(k):
        nonlocal i
        v = [float(t[i + j]) for j in range(k)]
        i += k
        return v

    while i < len(t):
        if re.match(r"[A-Za-z]", t[i]):
            cmd = t[i]
            i += 1
            if cmd in "Zz":
                if cur:
                    cur["closed"] = True
                    x, y = sx, sy
                cur = None
                continue
        rel = cmd.islower()
        c = cmd.upper()
        if c not in "CSQT":
            last = None
        if c == "M":
            nx, ny = nums(2)
            if rel:
                nx, ny = nx + x, ny + y
            x, y, sx, sy = nx, ny, nx, ny
            cur = {"pts": [(x, y)], "closed": False}
            subs.append(cur)
            cmd = "l" if rel else "L"
            continue
        if cur is None:
            cur = {"pts": [(x, y)], "closed": False}
            subs.append(cur)
        if c == "L":
            nx, ny = nums(2)
            if rel:
                nx, ny = nx + x, ny + y
            x, y = nx, ny
            cur["pts"].append((x, y))
        elif c == "H":
            nx, = nums(1)
            x = nx + x if rel else nx
            cur["pts"].append((x, y))
        elif c == "V":
            ny, = nums(1)
            y = ny + y if rel else ny
            cur["pts"].append((x, y))
        elif c in "CSQT":
            n = {"C": 6, "S": 4, "Q": 4, "T": 2}[c]
            a = nums(n)
            if rel:
                a = [a[k] + (x if k % 2 == 0 else y) for k in range(n)]
            refl = (2 * x - last[0], 2 * y - last[1]) if last and last[2] == ("C" if c in "CS" else "Q") else (x, y)
            if c == "S":
                a = [refl[0], refl[1]] + a
            elif c == "T":
                a = [refl[0], refl[1]] + a
            if c in "CS":
                c1, c2, e = (a[0], a[1]), (a[2], a[3]), (a[4], a[5])
                last = (a[2], a[3], "C")
            else:
                q, e = (a[0], a[1]), (a[2], a[3])
                c1 = (x + 2 / 3 * (q[0] - x), y + 2 / 3 * (q[1] - y))
                c2 = (e[0] + 2 / 3 * (q[0] - e[0]), e[1] + 2 / 3 * (q[1] - e[1]))
                last = (q[0], q[1], "Q")
            x0, y0 = x, y
            for st in range(1, 17):
                u = st / 16
                m = 1 - u
                px = m ** 3 * x0 + 3 * m * m * u * c1[0] + 3 * m * u * u * c2[0] + u ** 3 * e[0]
                py = m ** 3 * y0 + 3 * m * m * u * c1[1] + 3 * m * u * u * c2[1] + u ** 3 * e[1]
                cur["pts"].append((px, py))
            x, y = e
            continue
        elif c == "A":
            rx, ry, phi, fa, fs, nx, ny = nums(7)
            if rel:
                nx, ny = nx + x, ny + y
            cur["pts"].extend(arc_points(x, y, rx, ry, phi, int(fa), int(fs), nx, ny))
            x, y = nx, ny
        else:
            i += 1
    return subs


def draw_icon(size, shapes, ss=4):
    n = max(1, int(round(size)))
    big = n * ss
    k = big / 24
    im = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    dr = ImageDraw.Draw(im)
    for sh in shapes:
        kind = sh[0]
        if kind == "evenodd":
            _, d, fill = sh
            mask = Image.new("L", (big, big), 0)
            for sp in parse_path(d):
                pts = [(px * k, py * k) for px, py in sp["pts"]]
                if len(pts) < 3:
                    continue
                one = Image.new("L", (big, big), 0)
                ImageDraw.Draw(one).polygon(pts, fill=255)
                mask = ImageChops.difference(mask, one)
            im.paste(Image.new("RGBA", (big, big), fill), (0, 0), mask)
            continue
        if kind == "circle":
            _, cx, cy, r, fill, stroke, sw = sh
            box = [(cx - r) * k, (cy - r) * k, (cx + r) * k, (cy + r) * k]
            if fill:
                dr.ellipse(box, fill=fill)
            if stroke:
                dr.ellipse([box[0] - sw * k / 2, box[1] - sw * k / 2, box[2] + sw * k / 2, box[3] + sw * k / 2], outline=stroke, width=max(1, int(round(sw * k))))
            continue
        _, d, fill, stroke, sw = sh
        for sp in parse_path(d):
            pts = [(px * k, py * k) for px, py in sp["pts"]]
            if len(pts) < 2:
                continue
            if fill:
                dr.polygon(pts, fill=fill)
            if stroke:
                w = max(1, int(round(sw * k)))
                line = pts + [pts[0], pts[1]] if sp["closed"] else pts
                dr.line(line, fill=stroke, width=w, joint="curve")
                r = w / 2
                for px, py in pts:
                    dr.ellipse([px - r, py - r, px + r, py + r], fill=stroke)
    return im.resize((n, n), Image.LANCZOS)




EMOJI_BMP = set()
for a, b in [(0x231A, 0x231B), (0x23E9, 0x23EC), (0x23F0, 0x23F0), (0x23F3, 0x23F3), (0x25FD, 0x25FE), (0x2614, 0x2615), (0x2648, 0x2653), (0x267F, 0x267F), (0x2693, 0x2693), (0x26A1, 0x26A1), (0x26AA, 0x26AB), (0x26BD, 0x26BE), (0x26C4, 0x26C5), (0x26CE, 0x26CE), (0x26D4, 0x26D4), (0x26EA, 0x26EA), (0x26F2, 0x26F3), (0x26F5, 0x26F5), (0x26FA, 0x26FA), (0x26FD, 0x26FD), (0x2705, 0x2705), (0x270A, 0x270B), (0x2728, 0x2728), (0x274C, 0x274C), (0x274E, 0x274E), (0x2753, 0x2755), (0x2757, 0x2757), (0x2795, 0x2797), (0x27B0, 0x27B0), (0x27BF, 0x27BF), (0x2B1B, 0x2B1C), (0x2B50, 0x2B50), (0x2B55, 0x2B55)]:
    EMOJI_BMP.update(range(a, b + 1))


def is_mod(o):
    return o == 0xFE0F or 0x1F3FB <= o <= 0x1F3FF or o == 0x20E3 or 0xE0020 <= o <= 0xE007F


def emoji_len(s, i):
    o = ord(s[i])
    nxt = ord(s[i + 1]) if i + 1 < len(s) else 0
    if 0x1F1E6 <= o <= 0x1F1FF:
        return 2 if 0x1F1E6 <= nxt <= 0x1F1FF else 1
    if s[i] in "0123456789#*":
        j = i + 1
        if j < len(s) and ord(s[j]) == 0xFE0F:
            j += 1
        return j + 1 - i if j < len(s) and ord(s[j]) == 0x20E3 else 0
    if not ((0x1F000 <= o <= 0x1FAFF and not 0x1F3FB <= o <= 0x1F3FF) or o in EMOJI_BMP or (nxt == 0xFE0F and o > 0x7F)):
        return 0
    j = i + 1
    while True:
        while j < len(s) and is_mod(ord(s[j])):
            j += 1
        if j + 1 < len(s) and ord(s[j]) == 0x200D:
            j += 2
            continue
        break
    return j - i


class Fonts:
    def __init__(self):
        self.cache = {}
        self.missing = {}
        self.cjk = self.pick(CONFIG["FONT"], [
            "/system/fonts/NotoSansCJK-Regular.ttc", "/system/fonts/NotoSansCJKjp-Regular.otf",
            "/system/fonts/NotoSansJP-Regular.otf", "/system/fonts/SourceHanSansJP-Regular.otf",
            os.path.join(FONT_DIR, "*.tt[fc]"), os.path.join(FONT_DIR, "*.otf"), os.path.join(IG_FONT_DIR, "*.tt[fc]"), os.path.join(IG_FONT_DIR, "*.otf"),
            "/system/fonts/DroidSansJapanese.ttf", "/system/fonts/DroidSansFallbackFull.ttf", "/system/fonts/DroidSansFallback.ttf",
        ])
        if not self.cjk:
            raise Fail("日本語フォントが見つかりません。セットアップをもう一度実行してください")
        self.cjk_bold = None if self.variable(self.cjk) else self.pick(CONFIG["FONT_BOLD"], [
            "/system/fonts/NotoSansCJK-Bold.ttc", "/system/fonts/NotoSansCJKjp-Bold.otf", "/system/fonts/NotoSansJP-Bold.otf",
        ])
        self.latin = self.pick(CONFIG["LATIN_FONT"], ["/system/fonts/Roboto-Regular.ttf", "/system/fonts/RobotoStatic-Regular.ttf"])
        self.latin_bold = None
        if self.latin and not self.variable(self.latin):
            d = os.path.dirname(self.latin)
            self.latin_bold = self.pick(CONFIG["LATIN_FONT_BOLD"], [os.path.join(d, "Roboto-Bold.ttf"), os.path.join(d, "RobotoStatic-Bold.ttf"), os.path.join(d, "Roboto-Medium.ttf")])
        self.extra = None
        self.emoji_font = None
        self.emoji_tried = False

    def pick(self, conf, cands):
        for c in ([conf] if conf else []) + cands:
            for p in sorted(glob.glob(c)):
                if os.path.isfile(p) and os.access(p, os.R_OK):
                    return p
        return None

    def variable(self, path):
        try:
            f = ImageFont.truetype(path, 20)
            return any(b"eight" in a.get("name", b"") if isinstance(a.get("name"), bytes) else "eight" in str(a.get("name")) for a in f.get_variation_axes())
        except Exception:
            return False

    def weigh(self, f, w):
        try:
            axes = f.get_variation_axes()
        except Exception:
            return False
        vals = []
        hit = False
        for a in axes:
            n = a.get("name")
            n = n.decode("latin-1") if isinstance(n, bytes) else str(n)
            if "eight" in n:
                vals.append(max(a.get("minimum", w), min(a.get("maximum", w), w)))
                hit = True
            else:
                vals.append(a.get("default", 0))
        if not hit:
            return False
        try:
            f.set_variation_by_axes(vals)
            return True
        except Exception:
            return False

    def get(self, kind, size, fam="cjk"):
        key = (kind, round(size, 2), fam)
        if key in self.cache:
            return self.cache[key]
        bold = kind == "bold"
        w = int(CONFIG["WEIGHT_BOLD"] if bold else CONFIG["WEIGHT"])
        if fam == "cjk":
            base, bpath = self.cjk, self.cjk_bold
        elif fam == "latin":
            base, bpath = self.latin, self.latin_bold
        else:
            base, bpath = fam, None
        fake = False
        if bold and bpath:
            f = ImageFont.truetype(bpath, size)
            self.weigh(f, w)
        else:
            f = ImageFont.truetype(base, size)
            if not self.weigh(f, w) and bold:
                fake = True
        f.fake_bold = fake
        self.cache[key] = f
        return f

    def sig(self, f, ch):
        l, t, r, b = f.getbbox(ch)
        if r <= l or b <= t:
            return None
        im = Image.new("L", (r - l + 2, b - t + 2), 0)
        ImageDraw.Draw(im).text((1 - l, 1 - t), ch, font=f, fill=255)
        return (r - l, b - t, im.tobytes())

    def has(self, f, ch):
        k = (id(f), ch)
        if k in self.missing:
            return self.missing[k]
        try:
            nk = (id(f), None)
            if nk not in self.missing:
                self.missing[nk] = self.sig(f, chr(0x10FFFD))
            m = self.sig(f, ch)
            ok = m is not None and m != self.missing[nk]
        except Exception:
            ok = False
        self.missing[k] = ok
        return ok

    def extras(self):
        if self.extra is None:
            pats = ["/system/fonts/Roboto-Regular.ttf", "/system/fonts/NotoSans*-Regular.tt[fc]", "/system/fonts/NotoSansSymbols*.ttf", "/system/fonts/*.tt[fc]", "/system/fonts/*.otf"]
            seen, out = set(), []
            for p in pats:
                for f in sorted(glob.glob(p)):
                    if f not in seen and "Emoji" not in f and f not in (self.cjk, self.cjk_bold, self.latin, self.latin_bold):
                        seen.add(f)
                        out.append(f)
            self.extra = out[:80]
        return self.extra

    def for_char(self, kind, size, ch):
        if self.latin and (ord(ch) < 0x2E80 or 0xFF61 <= ord(ch) <= 0xFFDC) and not 0x3000 <= ord(ch) <= 0x30FF and ch not in "、。・「」『』【】〜～ー…‥※〇":
            g = self.get(kind, size, "latin")
            if ch.isspace() or self.has(g, ch):
                return g
        f = self.get(kind, size)
        if ch.isspace() or self.has(f, ch):
            return f
        for p in self.extras():
            try:
                g = self.get(kind, size, p)
            except Exception:
                continue
            if self.has(g, ch):
                return g
        return f

    def runs(self, text, kind, size):
        out = []
        for ch in text:
            f = self.for_char(kind, size, ch)
            if out and out[-1][0] is f:
                out[-1][1] += ch
            else:
                out.append([f, ch])
        return out

    def width(self, text, kind, size):
        return sum(f.getlength(t) for f, t in self.runs(text, kind, size))

    def metrics(self, size):
        a, d = self.get("reg", size).getmetrics()
        return a, d

    def system_emoji(self):
        if self.emoji_tried:
            return self.emoji_font
        self.emoji_tried = True
        cands = ([CONFIG["EMOJI_FONT"]] if CONFIG["EMOJI_FONT"] else []) + ["/system/fonts/NotoColorEmojiLegacy.ttf", "/system/fonts/NotoColorEmoji.ttf", "/system/fonts/SamsungColorEmoji.ttf", "/system/fonts/*ColorEmoji*.ttf", "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"]
        for c in cands:
            for p in sorted(glob.glob(c)):
                for sz in (109, 136, 128, 96, 72, 160):
                    try:
                        f = ImageFont.truetype(p, sz)
                        im = render_with_font(f, "\U0001F600")
                        if im is not None:
                            self.emoji_font = f
                            return f
                        break
                    except OSError:
                        continue
        return None


def render_with_font(f, s):
    try:
        l, t, r, b = f.getbbox(s)
    except Exception:
        return None
    if r <= l or b <= t:
        return None
    im = Image.new("RGBA", (r - l + 4, b - t + 4), (0, 0, 0, 0))
    ImageDraw.Draw(im).text((2 - l, 2 - t), s, font=f, embedded_color=True)
    px = im.convert("RGB").getcolors(1 << 20) or []
    colored = any((abs(c[0] - c[1]) > 30 or abs(c[1] - c[2]) > 30) for _, c in px)
    bb = im.getbbox()
    if not bb or not colored:
        return None
    return im.crop(bb)


class Emoji:
    def __init__(self, fonts):
        self.fonts = fonts
        self.cache = {}
        os.makedirs(os.path.join(CACHE, "emoji"), exist_ok=True)

    def twemoji(self, s):
        cps = [ord(c) for c in s]
        names = []
        if 0x200D not in cps:
            names.append("-".join(f"{c:x}" for c in cps if c != 0xFE0F))
        names.append("-".join(f"{c:x}" for c in cps))
        names.append("-".join(f"{c:x}" for c in cps if c != 0xFE0F))
        for n in dict.fromkeys(names):
            p = os.path.join(CACHE, "emoji", n + ".png")
            if os.path.exists(p):
                try:
                    return Image.open(p).convert("RGBA")
                except Exception:
                    pass
            if os.path.exists(p + ".none"):
                continue
            try:
                _, _, b = http(TWEMOJI.format(n), timeout=10)
                with open(p, "wb") as f:
                    f.write(b)
                return Image.open(io.BytesIO(b)).convert("RGBA")
            except urllib.error.HTTPError:
                open(p + ".none", "w").close()
            except Exception:
                return None
        return None

    def get(self, s):
        if s in self.cache:
            return self.cache[s]
        simple = len([c for c in s if ord(c) != 0xFE0F]) <= 1
        im = None
        order = ["font", "tw"] if (simple or features.check("raqm")) else ["tw", "font"]
        for way in order:
            if way == "font":
                f = self.fonts.system_emoji()
                im = render_with_font(f, s) if f else None
            else:
                im = self.twemoji(s)
            if im is not None:
                break
        if im is None and len(s) > 1:
            head = s.split("\u200d")[0]
            im = self.get(head if head != s else s[0])
        self.cache[s] = im
        return im



NO_START = set("、。，．,.)）」』】〕〉》］｝!?！？ーぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶ・：；:;…‥〜～")


SW_PATHS = {
    "reply": "M10.5 4.5h3a7 7 0 010 14H12l-5.5 3.2v-4A7 7 0 0110.5 4.5z",
    "rt": "M2.5 8L6 4.5 9.5 8M6 5v10.5a3 3 0 003 3h4M21.5 16L18 19.5 14.5 16M18 19V8.5a3 3 0 00-3-3h-4",
    "like": "M12 20s-8-4.6-8-10.4C4 6.9 6 5 8.4 5c1.6 0 2.9.8 3.6 2.1C12.7 5.8 14 5 15.6 5 18 5 20 6.9 20 9.6 20 15.4 12 20 12 20z",
    "views": "M5 20v-7M10 20V5M15 20v-9M20 20V9",
    "bm": "M6.5 5.5a1.5 1.5 0 011.5-1.5h8a1.5 1.5 0 011.5 1.5V20.5L12 16.6l-5.5 3.9z",
    "link": "M10 14a4 4 0 005.7 0l3-3a4 4 0 00-5.7-5.7l-1 1M14 10a4 4 0 00-5.7 0l-3 3a4 4 0 005.7 5.7l1-1",
    "share": "M12 15V4.5M7.5 9L12 4.5 16.5 9M4.5 14.5v4a2 2 0 002 2h11a2 2 0 002-2v-4",
}
PLAY = "M8 5.5L19.5 12L8 18.5Z"
BADGE_DOTS = [(12, 12, 8), (18.90, 12.00, 3.7), (16.88, 16.88, 3.7), (12.00, 18.90, 3.7), (7.12, 16.88, 3.7), (5.10, 12.00, 3.7), (7.12, 7.12, 3.7), (12.00, 5.10, 3.7), (16.88, 7.12, 3.7)]
ICON_CACHE = {}


def icon(name, size, color):
    key = (name, int(round(size)), color)
    if key in ICON_CACHE:
        return ICON_CACHE[key]
    if name == "play":
        shapes = [("path", PLAY, color, None, 0)]
    elif name == "badge":
        shapes = [("circle", cx, cy, r, color, None, 0) for cx, cy, r in BADGE_DOTS] + [("path", "M7.7 12.2l2.9 2.9 5.7-6", None, (255, 255, 255, 255), 2.3)]
    else:
        shapes = [("path", SW_PATHS[name], None, color, 1.9)]
    im = draw_icon(size, shapes)
    ICON_CACHE[key] = im
    return im


def round_mask(W, H, r):
    m = Image.new("L", (W, H), 255)
    r = int(round(min(r, W / 2, H / 2)))
    if r <= 0:
        return m
    q = Image.new("L", (r * 4, r * 4), 0)
    ImageDraw.Draw(q).pieslice([0, 0, r * 8 - 1, r * 8 - 1], 180, 270, fill=255)
    q = q.resize((r, r), Image.LANCZOS)
    m.paste(q, (0, 0))
    m.paste(q.transpose(Image.FLIP_LEFT_RIGHT), (W - r, 0))
    m.paste(q.transpose(Image.FLIP_TOP_BOTTOM), (0, H - r))
    m.paste(q.transpose(Image.ROTATE_180), (W - r, H - r))
    return m


def ring_mask(W, H, r, bw):
    outer = round_mask(W, H, r)
    inner = Image.new("L", (W, H), 0)
    if W > 2 * bw and H > 2 * bw:
        inner.paste(round_mask(W - 2 * bw, H - 2 * bw, max(0, r - bw)), (bw, bw))
    return ImageChops.subtract(outer, inner)


def cover(img, W, H, ph):
    W, H = max(1, int(round(W))), max(1, int(round(H)))
    if img is None:
        return Image.new("RGBA", (W, H), ph)
    k = max(W / img.width, H / img.height)
    nw, nh = max(W, int(math.ceil(img.width * k))), max(H, int(math.ceil(img.height * k)))
    r = img.resize((nw, nh), Image.LANCZOS)
    l, t = (nw - W) // 2, (nh - H) // 2
    return r.crop((l, t, l + W, t + H))


class XCard:
    def __init__(self, chain):
        self.chain = chain
        self.c = {k: rgb(v) for k, v in THEMES.get(CONFIG["THEME"], THEMES["light"]).items()}
        self.fonts = Fonts()
        self.emoji = Emoji(self.fonts)
        self.im = None
        self.dr = None
        self.S = 1.0
        for tw in chain:
            tw["_lc"] = link_card(tw)
            for it in media_list(tw)[:4]:
                self.media_img(it)
            q = tw.get("quote")
            if q and CONFIG["SHOW_QUOTE"]:
                for it in media_list(q)[:4]:
                    self.media_img(it)

    def atoms(self, segs, size):
        out = []
        word = None
        for text, kind, colors in segs:
            i = 0
            while i < len(text):
                ch = text[i]
                col = colors[i] if isinstance(colors, list) else colors
                n = emoji_len(text, i)
                if ch == "\n":
                    word = None
                    out.append({"t": "br"})
                    i += 1
                    continue
                if ch in " \t\r":
                    word = None
                    if ch != "\r":
                        out.append({"t": "sp", "kind": kind})
                    i += 1
                    continue
                if n:
                    word = None
                    e = self.emoji.get(text[i:i + n])
                    ew = size * 1.15 * e.width / e.height + size * 0.05 if e is not None else self.fonts.width(text[i:i + n], kind, size)
                    out.append({"t": "em", "s": text[i:i + n], "w": max(size * 1.2, ew)})
                    i += n
                    continue
                if ord(ch) >= 0x2E80 or ch in NO_START or ord(ch) in (0x3000,):
                    word = None
                    out.append({"t": "ch", "pieces": [[ch, kind, col]], "w": self.fonts.width(ch, kind, size), "ns": ch in NO_START})
                    i += 1
                    continue
                if word is None:
                    word = {"t": "wd", "pieces": [], "w": 0}
                    out.append(word)
                if word["pieces"] and word["pieces"][-1][1] == kind and word["pieces"][-1][2] == col:
                    word["pieces"][-1][0] += ch
                else:
                    word["pieces"].append([ch, kind, col])
                i += 1
        for a in out:
            if a["t"] == "wd":
                a["w"] = sum(self.fonts.width(t, k, size) for t, k, _ in a["pieces"])
        return out

    def wrap(self, atoms, maxw, size):
        lines, line, x = [], [], 0.0
        spw = self.fonts.width(" ", "reg", size)

        def flush():
            nonlocal line, x
            while line and line[-1][0]["t"] == "sp":
                line.pop()
            lines.append(line)
            line, x = [], 0.0

        def place(a, w):
            nonlocal x
            line.append((a, x))
            x += w

        for a in atoms:
            t = a["t"]
            if t == "br":
                flush()
                continue
            if t == "sp":
                if line and line[-1][0]["t"] != "sp":
                    place(a, spw)
                continue
            w = a["w"]
            if x + w <= maxw + 0.01 or not line or (t == "ch" and a.get("ns")):
                if w > maxw and t == "wd":
                    for piece in a["pieces"]:
                        for ch in piece[0]:
                            cw = self.fonts.width(ch, piece[1], size)
                            if x + cw > maxw + 0.01 and line:
                                flush()
                            place({"t": "wd", "pieces": [[ch, piece[1], piece[2]]], "w": cw}, cw)
                else:
                    place(a, w)
                continue
            flush()
            if w > maxw and t == "wd":
                for piece in a["pieces"]:
                    for ch in piece[0]:
                        cw = self.fonts.width(ch, piece[1], size)
                        if x + cw > maxw + 0.01 and line:
                            flush()
                        place({"t": "wd", "pieces": [[ch, piece[1], piece[2]]], "w": cw}, cw)
            else:
                place(a, w)
        flush()
        return lines

    def draw_text(self, dr, im, x, base, text, kind, size, color):
        for f, t in self.fonts.runs(text, kind, size):
            if getattr(f, "fake_bold", False):
                dr.text((x, base), t, font=f, fill=color, anchor="ls", stroke_width=max(1, int(round(size * 0.035))), stroke_fill=color)
            else:
                dr.text((x, base), t, font=f, fill=color, anchor="ls")
            x += f.getlength(t)
        return x

    def draw_emoji(self, im, dr, x, base, s, size, kind, color):
        e = self.emoji.get(s)
        if e is None:
            self.draw_text(dr, im, x, base, s, kind, size, color)
            return
        h = int(round(size * 1.15))
        w = max(1, int(round(e.width * h / e.height)))
        e = e.resize((w, h), Image.LANCZOS)
        im.alpha_composite(e, (int(round(x + max(0, size * 1.2 - w) / 2)), int(round(base - size * 0.95))))

    def draw_lines(self, im, dr, lines, left, top, size, lh):
        a, d = self.fonts.metrics(size)
        y = top
        for line in lines:
            base = y + (lh - (a + d)) / 2 + a
            for at, ax in line:
                if at["t"] in ("wd", "ch"):
                    xx = left + ax
                    for t, k, col in at["pieces"]:
                        xx = self.draw_text(dr, im, xx, base, t, k, size, col)
                elif at["t"] == "em":
                    self.draw_emoji(im, dr, left + ax, base, at["s"], size, "reg", self.c["text"])
            y += lh
        return y

    def ellipsize(self, text, kind, size, maxw):
        if self.fonts.width(text, kind, size) <= maxw:
            return text
        while text and self.fonts.width(text + "…", kind, size) > maxw:
            text = text[:-1]
        return text + "…"

    def u(self, v):
        return v * self.S

    def fs(self, n):
        return round(n * float(CONFIG["TEXT_SIZE"]) * 10) / 10 * self.S

    def lh(self, size):
        a, d = self.fonts.metrics(size)
        return a + d

    def media_img(self, it):
        vid = bool(it.get("type")) and it.get("type") != "photo"
        src = (it.get("thumbnail_url") or it.get("url")) if vid else large_img(it.get("url"))
        return load_image(src), vid

    def fill(self, mask, x, y, color):
        if self.im is None:
            return
        layer = Image.new("RGBA", mask.size, color[:3] + (0,))
        a = color[3] if len(color) > 3 else 255
        layer.putalpha(mask if a == 255 else mask.point(lambda v: v * a // 255))
        self.im.alpha_composite(layer, (int(round(x)), int(round(y))))

    def put_tile(self, tile, x, y, r, border=True):
        if self.im is None:
            return
        W, H = tile.size
        R = int(round(r))
        base = self.im.crop((int(round(x)), int(round(y)), int(round(x)) + W, int(round(y)) + H))
        base.paste(tile, (0, 0), round_mask(W, H, R))
        self.im.paste(base, (int(round(x)), int(round(y))))
        if border:
            self.fill(ring_mask(W, H, R, max(1, int(round(self.S)))), x, y, self.c["line"])

    def put_icon(self, ic, x, y):
        if self.im is not None:
            self.im.alpha_composite(ic, (int(round(x)), int(round(y))))

    def para(self, segs, size, width):
        return self.wrap(self.atoms(segs, size), width, size)

    def draw_para(self, lines, x, y, size, lh):
        if self.im is not None:
            self.draw_lines(self.im, self.dr, lines, x, y, size, lh)
        return lh * len(lines)

    def one_line(self, segs, size, maxw):
        atoms = [a for a in self.atoms(segs, size) if a["t"] != "br"]
        spw = self.fonts.width(" ", "reg", size)
        wd = lambda a: spw if a["t"] == "sp" else a["w"]
        total = sum(wd(a) for a in atoms)
        if total > maxw + 0.01:
            kind = segs[0][1] if segs else "reg"
            col = segs[0][2] if segs and not isinstance(segs[0][2], list) else self.c["text"]
            ell = self.fonts.width("…", kind, size)
            flat = []
            for a in atoms:
                if a["t"] == "wd" and len(a["pieces"]) and sum(len(p[0]) for p in a["pieces"]) > 1:
                    for p in a["pieces"]:
                        for ch in p[0]:
                            flat.append({"t": "wd", "pieces": [[ch, p[1], p[2]]], "w": self.fonts.width(ch, p[1], size)})
                else:
                    flat.append(a)
            atoms, x = [], 0.0
            for a in flat:
                if x + wd(a) + ell > maxw + 0.01:
                    break
                atoms.append(a)
                x += wd(a)
            while atoms and atoms[-1]["t"] == "sp":
                x -= spw
                atoms.pop()
            atoms.append({"t": "ch", "pieces": [["…", kind, col]], "w": ell})
        line, x = [], 0.0
        for a in atoms:
            line.append((a, x))
            x += wd(a)
        return line, x

    def draw_one(self, line, x, y, size):
        if self.im is not None and line:
            self.draw_lines(self.im, self.dr, [line], x, y, size, self.lh(size))

    def rich(self, text, size):
        c = self.c
        out, cols, pos = [], [], 0
        for m in re.finditer(r"https?://[^\s<]+", text):
            seg = text[pos:m.start()]
            out.append(seg)
            cols += [0] * len(seg)
            d = re.sub(r"^https?://(www\.)?", "", m.group(0))
            if len(d) > 30:
                d = d[:29] + "…"
            out.append(d)
            cols += [2] * len(d)
            pos = m.end()
        out.append(text[pos:])
        cols += [0] * (len(text) - pos)
        s = "".join(out)
        for m in re.finditer(r"(^|[^\w@])@(\w{1,15})", s, re.A):
            if cols[m.start(2) - 1] == 0:
                for k in range(m.start(2) - 1, m.end(2)):
                    cols[k] = 1
        for m in re.finditer(r"(^|[\s　])([#＃][^\s　#＃<]+)", s):
            if cols[m.start(2)] == 0:
                for k in range(m.start(2), m.end(2)):
                    cols[k] = 1
        return [(s, "reg", [c["link"] if v else c["text"] for v in cols])]

    def avatar(self, a, x, y, d):
        if self.im is None:
            return
        D = max(1, int(round(d)))
        img = load_image(avatar_url(a))
        if img is not None:
            side = min(img.width, img.height)
            l, t = (img.width - side) // 2, (img.height - side) // 2
            img = img.crop((l, t, l + side, t + side)).resize((D, D), Image.LANCZOS)
        else:
            img = Image.new("RGBA", (D, D), self.c["line"])
        mask = Image.new("L", (D * 4, D * 4), 0)
        ImageDraw.Draw(mask).ellipse([0, 0, D * 4 - 1, D * 4 - 1], fill=255)
        mask = mask.resize((D, D), Image.LANCZOS)
        circ = Image.new("RGBA", (D, D), (0, 0, 0, 0))
        circ.paste(img, (0, 0), mask)
        self.im.alpha_composite(circ, (int(round(x)), int(round(y))))

    def badge(self, a, size):
        return icon("badge", size, rgb(badge_color(a)))

    def media(self, lst, x, y, w, maxh):
        items = []
        for it in lst[:4]:
            img, vid = self.media_img(it)
            iw = it.get("width") or (img.width if img else 16)
            ih = it.get("height") or (img.height if img else 9)
            items.append((img, vid, iw, ih))
        n = len(items)
        if not n:
            return 0
        S = self.S
        if n == 1:
            full = round(w * items[0][3] / items[0][2])
            h = full if CONFIG["FULL_MEDIA"] else min(full, round(maxh * S))
            cells = [(0, 0, w, h)]
        else:
            h = round(w * 9 / 16)
            g = 2 * S
            cw = (w - g) / 2
            ch = (h - g) / 2
            if n == 2:
                cells = [(0, 0, cw, h), (cw + g, 0, w - cw - g, h)]
            elif n == 3:
                cells = [(0, 0, cw, h), (cw + g, 0, w - cw - g, ch), (cw + g, ch + g, w - cw - g, h - ch - g)]
            else:
                cells = [(0, 0, cw, ch), (cw + g, 0, w - cw - g, ch), (0, ch + g, cw, h - ch - g), (cw + g, ch + g, w - cw - g, h - ch - g)]
        if self.im is not None:
            W, H = int(round(w)), int(round(h))
            tile = Image.new("RGBA", (W, H), self.c["bg"])
            for (img, vid, _, _), (cx, cy, cw_, ch_) in zip(items, cells):
                px, py = int(round(cx)), int(round(cy))
                pw, ph = int(round(cx + cw_)) - px, int(round(cy + ch_)) - py
                tile.paste(cover(img, pw, ph, self.c["line"]), (px, py))
                if vid:
                    d = int(round(66 * S))
                    m = Image.new("L", (d * 4, d * 4), 0)
                    ImageDraw.Draw(m).ellipse([0, 0, d * 4 - 1, d * 4 - 1], fill=255)
                    m = m.resize((d, d), Image.LANCZOS).point(lambda v: v * 140 // 255)
                    dot = Image.new("RGBA", (d, d), (0, 0, 0, 0))
                    dot.putalpha(m)
                    ox, oy = px + (pw - d) // 2, py + (ph - d) // 2
                    tile.alpha_composite(dot, (ox, oy))
                    pl = icon("play", 50 * S, (255, 255, 255, 255))
                    pl = pl.crop(pl.getchannel("A").getbbox())
                    tile.alpha_composite(pl, (int(round(ox + (d - pl.width) / 2 + pl.width * 0.1)), int(round(oy + (d - pl.height) / 2))))
            self.put_tile(tile, x, y, 16 * S)
        return h

    def bar(self, x, y, w, items, isz, size, gap, pt, pb, margin):
        S = self.S
        lh = self.lh(size)
        a, d = self.fonts.metrics(size)
        h = max(isz, lh)
        ws = []
        for name, n in items:
            t = fmt(n) if n else ""
            ws.append((name, t, isz + ((gap + self.fonts.width(t, "reg", size)) if t else 0)))
        left, total = x - margin, w + 2 * margin
        space = (total - sum(v[2] for v in ws)) / max(1, len(ws) - 1)
        if self.im is not None:
            cy = y + pt + h / 2
            bx = left
            for name, t, iw in ws:
                ic = icon(name, isz, self.c["sub"])
                self.put_icon(ic, bx, cy - ic.height / 2)
                if t:
                    self.draw_text(self.dr, self.im, bx + isz + gap, cy - (a + d) / 2 + a, t, "reg", size, self.c["sub"])
                bx += iw + space
        return pt + h + pb

    def name_row(self, a, x, y, w, size, bsize, handle=True, extra=None, idgap=None):
        S = self.S
        nm = [(a.get("name") or "", "bold", self.c["text"])]
        idt = [("@" + (a.get("screen_name") or ""), "reg", self.c["sub"])]
        g = 3 * S if idgap is None else idgap
        bw = (bsize + g) if is_verified(a) else 0
        nl, nw = self.one_line(nm, size, 10 ** 9)
        il, iw = self.one_line(idt, size, 10 ** 9) if handle else ([], 0)
        el, ew = self.one_line([(extra, "reg", self.c["sub"])], size, 10 ** 9) if extra else ([], 0)
        igap = (g + 2 * S) if handle else 0
        egap = (g + 4 * S) if extra else 0
        if nw + bw + igap + iw + egap + ew > w:
            room = w - nw - bw - igap - egap - ew
            if handle and room >= self.fonts.width("@…", "reg", size):
                il, iw = self.one_line(idt, size, room)
            else:
                il, iw, igap = [], 0, 0
                nl, nw = self.one_line(nm, size, max(0, w - bw - egap - ew))
        h = max(self.lh(size), bsize)
        ty = y + (h - self.lh(size)) / 2
        self.draw_one(nl, x, ty, size)
        cx = x + nw
        if bw:
            b = self.badge(a, bsize)
            self.put_icon(b, cx + g, y + (h - b.height) / 2)
            cx += bw
        if il:
            self.draw_one(il, cx + igap, ty, size)
            cx += igap + iw
        if el:
            self.draw_one(el, cx + egap, ty, size)
        return h

    def quote(self, q, x, y, w):
        if not CONFIG["SHOW_QUOTE"] or not q:
            return 0
        S = self.S
        b = S
        size = self.fs(15)
        qa = q.get("author") or {}
        iy = y + b + 12 * S
        rowh = max(20 * S, self.lh(size))
        self.avatar(qa, x + b + 12 * S, iy + (rowh - 20 * S) / 2, 20 * S)
        self.name_row(qa, x + b + 12 * S + 26 * S, iy + (rowh - max(self.lh(size), 15 * S)) / 2, w - 2 * b - 24 * S - 26 * S, size, 15 * S, idgap=4 * S)
        iy += rowh + 4 * S
        lh = size * 1.45
        text = q.get("text") or ""
        if text:
            iy += self.draw_para(self.para(self.rich(text, size), size, w - 2 * b - 24 * S), x + b + 12 * S, iy, size, lh)
        iy += 12 * S
        mh = self.media(media_list(q), x + b + 12 * S, iy, w - 2 * b - 24 * S, 300)
        if mh:
            iy += mh + 12 * S
        h = iy + b - y
        if self.im is not None:
            W, H = int(round(w)), int(round(h))
            self.fill(ring_mask(W, H, int(round(16 * S)), max(1, int(round(S)))), x, y, self.c["line"])
        return h

    def link(self, lc, x, y, w):
        if not lc:
            return 0
        S = self.S
        size13 = self.fs(13)
        if lc["big"]:
            h = round(w / 1.91)
            if self.im is not None:
                self.put_tile(cover(lc["img"], w, h, self.c["line"]), x, y, 16 * S)
                ol, ow = self.one_line([(cut(lc["title"], 40), "reg", (255, 255, 255, 255))], size13, w - 24 * S - 10 * S)
                bh = 18 * S
                bx, by = x + 12 * S, y + h - 12 * S - bh
                bwid = int(round(ow + 10 * S))
                self.fill(round_mask(bwid, int(round(bh)), int(round(4 * S))), bx, by, (0, 0, 0, 196))
                self.draw_one(ol, bx + 5 * S, by + (bh - self.lh(size13)) / 2, size13)
                fl, _ = self.one_line([("場所: " + lc["domain"], "reg", self.c["sub"])], size13, w - 12 * S)
                self.draw_one(fl, x + 12 * S, y + h + 4 * S, size13)
            return h + 4 * S + self.lh(size13)
        size = self.fs(15)
        lh = size * 1.35
        tw = w - 2 * S - 112 * S - S - 24 * S
        blocks = [self.para([(lc["domain"], "reg", self.c["sub"])], size, tw), self.para([(cut(lc["title"], 44), "reg", self.c["text"])], size, tw)]
        if lc.get("desc"):
            blocks.append(self.para([(cut(lc["desc"], 40), "reg", self.c["sub"])], size, tw))
        th = sum(len(bl) * lh for bl in blocks) + 2 * S * (len(blocks) - 1)
        h = max(112 * S, th + 20 * S + 2 * S)
        if self.im is not None:
            W, H = int(round(w)), int(round(h))
            tile = Image.new("RGBA", (W, H), self.c["bg"])
            tws = int(round(113 * S))
            if lc.get("img") is not None:
                tile.paste(cover(lc["img"], tws, H, self.c["line"]), (0, 0))
            else:
                tile.paste(Image.new("RGBA", (tws, H), self.c["noimg"]), (0, 0))
                ic = icon("link", 30 * S, self.c["sub"])
                tile.alpha_composite(ic, ((tws - ic.width) // 2, (H - ic.height) // 2))
            tile.paste(Image.new("RGBA", (max(1, int(round(S))), H), self.c["line"]), (tws, 0))
            self.put_tile(tile, x, y, 16 * S)
            ty = y + (h - th) / 2
            for bl in blocks:
                ty += self.draw_para(bl, x + tws + S + 12 * S, ty, size, lh) + 2 * S
        return h

    def body_of(self, tw):
        lc = tw.get("_lc")
        return strip_reply_mentions(tw, lc["text"] if lc else (tw.get("text") or ""))

    def single(self, t, x, y, w):
        S = self.S
        a = t.get("author") or {}
        y0 = y
        ns, hs = self.fs(16), self.fs(15)
        block = self.lh(ns) + S + self.lh(hs)
        hh = max(40 * S, block)
        self.avatar(a, x, y + (hh - 40 * S) / 2, 40 * S)
        ty = y + (hh - block) / 2
        nm = [(a.get("name") or "", "bold", self.c["text"])]
        bw = 21 * S if is_verified(a) else 0
        nl, nw = self.one_line(nm, ns, w - 50 * S - bw)
        rowh = self.lh(ns)
        self.draw_one(nl, x + 50 * S, ty, ns)
        if bw:
            b = self.badge(a, 18 * S)
            self.put_icon(b, x + 50 * S + nw + 3 * S, ty + (rowh - b.height) / 2)
        hl, _ = self.one_line([("@" + (a.get("screen_name") or ""), "reg", self.c["sub"])], hs, w - 50 * S)
        self.draw_one(hl, x + 50 * S, ty + rowh + S, hs)
        y += hh + 12 * S
        body = self.body_of(t)
        if body:
            size = self.fs(17)
            y += self.draw_para(self.para(self.rich(body, size), size, w), x, y, size, size * 1.5) + 12 * S
        mh = self.media(media_list(t), x, y, w, 520)
        if mh:
            y += mh + 12 * S
        qh = self.quote(t.get("quote"), x, y, w)
        if qh:
            y += qh + 12 * S
        lh_ = self.link(t.get("_lc"), x, y, w)
        if lh_:
            y += lh_ + 12 * S
        ms = self.fs(15)
        segs = [(jp_date(t.get("created_timestamp")), "reg", self.c["sub"])]
        if CONFIG["SHOW_STATS"] and t.get("views"):
            segs += [(" · ", "reg", self.c["sub"]), (fmt(t["views"]), "bold", self.c["text"]), ("回表示", "reg", self.c["sub"])]
        y += 6 * S
        y += self.draw_para(self.para(segs, ms, w), x, y, ms, self.lh(ms)) + 10 * S
        if CONFIG["SHOW_STATS"]:
            bm = t.get("bookmarks", t.get("bookmark_count"))
            y += self.bar(x, y, w, [("reply", t.get("replies")), ("rt", t.get("retweets")), ("like", t.get("likes")), ("bm", bm), ("share", None)], 22 * S, ms, 8 * S, 8 * S, 10 * S, 6 * S)
        return y - y0

    def thread_item(self, tw, x, y, w, last):
        S = self.S
        a = tw.get("author") or {}
        rx, rw = x + 50 * S, w - 50 * S
        ry = y
        size = self.fs(15)
        ry += self.name_row(a, rx, ry, rw, size, 16 * S, extra="· " + short_date(tw.get("created_timestamp")))
        body = self.body_of(tw)
        if body:
            ry += 2 * S
            ry += self.draw_para(self.para(self.rich(body, size), size, rw), rx, ry, size, size * 1.45) + 10 * S
        mh = self.media(media_list(tw), rx, ry, rw, 520)
        if mh:
            ry += mh + 12 * S
        qh = self.quote(tw.get("quote"), rx, ry, rw)
        if qh:
            ry += qh + 12 * S
        lh_ = self.link(tw.get("_lc"), rx, ry, rw)
        if lh_:
            ry += lh_ + 12 * S
        if CONFIG["SHOW_STATS"]:
            ry += self.bar(rx, ry, rw, [("reply", tw.get("replies")), ("rt", tw.get("retweets")), ("like", tw.get("likes")), ("views", tw.get("views")), ("bm", None), ("share", None)], 18 * S, self.fs(13), 4 * S, 2 * S, 0, 4 * S)
        ry += 14 * S
        h = max(ry - y, 52 * S)
        self.avatar(a, x, y + 4 * S, 40 * S)
        if not last and self.im is not None:
            top, bot = y + 48 * S, y + h - 4 * S
            if bot > top:
                self.fill(Image.new("L", (max(1, int(round(2 * S))), int(round(bot - top))), 255), x + 19 * S, top, self.c["line"])
        return h

    def layout(self, S):
        self.S = S
        x, w = 16 * S, (float(CONFIG["WIDTH"]) - 32) * S
        y = 16 * S
        if len(self.chain) > 1:
            for i, tw in enumerate(self.chain):
                y += self.thread_item(tw, x, y, w, i == len(self.chain) - 1)
        else:
            y += self.single(self.chain[0], x, y, w)
        return y + 4 * S

    def render(self):
        W = float(CONFIG["WIDTH"])
        S = float(CONFIG["SCALE"])
        ch = self.layout(S) / S
        s2 = S
        if W * ch * s2 * s2 > 16000000:
            s2 = math.sqrt(16000000 / (W * ch))
        if ch * s2 > 16000:
            s2 = 16000 / ch
        if s2 != S:
            ch = self.layout(s2) / s2
        self.im = Image.new("RGBA", (int(round(W * s2)), int(math.ceil(ch * s2))), self.c["bg"])
        self.dr = ImageDraw.Draw(self.im)
        self.layout(s2)
        out = self.im.convert("RGB")
        self.im = self.dr = None
        return out



def clipboard():
    if not shutil.which("termux-clipboard-get"):
        return ""
    try:
        return subprocess.run(["termux-clipboard-get"], stdout=subprocess.PIPE, text=True, timeout=5).stdout.strip()
    except Exception:
        return ""


def jpeg():
    return str(CONFIG["FORMAT"]).lower() in ("jpg", "jpeg")


def file_path(chain, user):
    first = chain[0]
    fa = first.get("author") or {}
    name = (fa.get("name") or fa.get("screen_name") or user) if CONFIG["NAME_BY"] == "name" else (fa.get("screen_name") or user)
    acct = re.sub(r'[\\/:*?"<>|\r\n]', "", str(name)).strip() or user
    base = f"{acct}_{jst(first.get('created_timestamp')).strftime('%Y%m%d_%H%M%S')}"
    if jpeg():
        return os.path.join(CONFIG["SAVE_DIR"], base + "_card.jpg")
    out = os.path.join(CONFIG["SAVE_DIR"], base + ".png")
    if os.path.exists(out):
        try:
            with Image.open(out) as old:
                mine = old.info.get("Software") == SOFTWARE
        except Exception:
            mine = False
        if not mine:
            out = os.path.join(CONFIG["SAVE_DIR"], base + "_card.png")
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    if "--dark" in flags:
        CONFIG["THEME"] = "dark"
    if "--light" in flags:
        CONFIG["THEME"] = "light"
    if "--png" in flags:
        CONFIG["FORMAT"] = "png"
    if "--jpg" in flags:
        CONFIG["FORMAT"] = "jpg"
    if "--single" in flags:
        CONFIG["THREAD"] = False
    text = " ".join(args).strip() or clipboard()
    m = URL_RE.search(text)
    if not m and re.search(r"https?://t\.co/\w+", text):
        try:
            _, final, _ = http(re.search(r"https?://t\.co/\w+", text).group(0))
            m = URL_RE.search(final)
        except Exception:
            m = None
    if not m:
        raise Fail("XのポストURLが見つかりません")
    user, tid = m.group(1), m.group(2)
    if user.lower() in ("i", "web"):
        user = ""
    print("━━━━ X画像化 ━━━━")
    print(m.group(0), "\n")
    print("取得中…")
    chain = fetch_chain(user, tid)
    if len(chain) > 1:
        print(f"スレッド {len(chain)}件をまとめます")
    print("画像を作成中…")
    out_im = XCard(chain).render()
    os.makedirs(CONFIG["SAVE_DIR"], exist_ok=True)
    out = file_path(chain, user or "X")
    if jpeg():
        out_im.save(out, "JPEG", quality=int(CONFIG["JPEG_QUALITY"]), subsampling=0, optimize=True)
    else:
        info = PngImagePlugin.PngInfo()
        info.add_text("Software", SOFTWARE)
        out_im.save(out, "PNG", pnginfo=info, compress_level=6)
    if shutil.which("termux-media-scan"):
        try:
            subprocess.run(["termux-media-scan", out], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        except Exception:
            pass
    print("\n✅ 保存完了")
    print("🖼", out, f"({out_im.width}x{out_im.height})")


if __name__ == "__main__":
    try:
        main()
    except Fail as e:
        print("❌ " + str(e))
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(1)
    except Exception as e:
        print("❌ エラー: " + str(e))
        sys.exit(1)
XCARD_EOF

cat > "$PREFIX/bin/xcard" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec python "$HOME/shortcuts/apps/x/xcard.py" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/xcard"

cat > "$SK/handlers/30-x.sh" <<'H_EOF'
#!/data/data/com.termux/files/usr/bin/bash
# match: ^https?://([a-z0-9-]+\.)?(x|twitter|fxtwitter|vxtwitter|fixupx|fixvx)\.com/
. "$HOME/shortcuts/core/lib.sh"
mode=1
if ! command -v xsave >/dev/null 2>&1; then
  mode=2
elif command -v xcard >/dev/null 2>&1 && printf '%s' "$1" | grep -Eq '/status(es)?/[0-9]+'; then
  echo "━━━━ X ━━━━"
  echo "  1: 保存（画像・動画）"
  echo "  2: 画像化（ポストをカード画像に）"
  echo "  3: 両方"
  read -r -p "番号（Enterで1）: " mode
fi
case "$mode" in
  2)
    if xcard "$1"; then sk_toast "X画像化: 完了"; sleep 1; sk_back "$1"; else sk_fail "画像化に失敗しました（削除・鍵アカウント・センシティブ設定のポストは取得できません）"; fi
    ;;
  3)
    xsave "$1" || echo "（画像・動画は保存できませんでした。画像化を続けます）"
    if xcard "$1"; then sk_toast "X保存＋画像化: 完了"; sleep 1; sk_back "$1"; else sk_fail "画像化に失敗しました"; fi
    ;;
  *)
    if xsave "$1"; then
      sk_toast "X保存: 完了"
      sleep 1
      sk_back "$1"
    else
      sk_fail "保存に失敗しました（削除・鍵アカウント・センシティブ設定のポストは取得できません）"
    fi
    ;;
esac
H_EOF

echo ""
echo "✅ セットアップ完了"
echo "・Xアプリで「共有 → Termux」を選ぶと、1:保存 / 2:画像化 / 3:両方 を選べます"
echo "・xcard <URL> / xcard（クリップボードのURL）/ xcard <URL> --dark でも作成できます"
echo "・JPGで保存します。PNGにしたいときは xcard <URL> --png"
echo "・返信のつながったスレッドはまとめて1枚になります。1件だけにするときは xcard <URL> --single"
