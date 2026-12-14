#!/data/data/com.termux/files/usr/bin/bash
set -e
echo "== Instagram画像化 セットアップ =="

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
APP="$SK/apps/instagram"
mkdir -p "$APP/fonts"
if ls /system/fonts/NotoSansCJK*.tt[fc] /system/fonts/NotoSansJP*.otf /system/fonts/NotoSansCJK*.otf >/dev/null 2>&1; then
  echo "端末の日本語フォントを使います"
elif ls "$APP"/fonts/*.ttf >/dev/null 2>&1; then
  echo "ダウンロード済みのフォントを使います"
else
  echo "日本語フォントをダウンロードしています（約10MB）…"
  curl -fL -o "$APP/fonts/NotoSansJP.ttf" "https://github.com/google/fonts/raw/main/ofl/notosansjp/NotoSansJP%5Bwght%5D.ttf" || { rm -f "$APP/fonts/NotoSansJP.ttf"; echo "フォントのダウンロードに失敗しました。端末のフォントで試します"; }
fi

echo "[4/4] スクリプトを配置しています…"
cat > "$APP/igcard.py" <<'IGCARD_EOF'
import os, re, sys, io, json, math, glob, html, shutil, subprocess, urllib.request, urllib.parse
from html.parser import HTMLParser
from datetime import datetime, timezone, timedelta
from PIL import Image, ImageChops, ImageDraw, ImageFont, PngImagePlugin, features

HOME = os.path.expanduser("~")
CONF_DIR = os.path.join(HOME, ".igsave")
COOKIE_FILE = os.path.join(CONF_DIR, "cookie.txt")
CACHE = os.path.join(HOME, ".cache", "igcard")
FONT_DIR = os.path.join(HOME, "shortcuts", "apps", "instagram", "fonts")


def read_json(p):
    try:
        with open(p, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


CONFIG = {
    "SAVE_DIR": "/storage/emulated/0/Pictures/Instagram",
    "THEME": "light",
    "CARD_WIDTH": 360,
    "MAX_SCALE": 3.5,
    "FONT_SIZE": 14,
    "LINE_HEIGHT": 1.3,
    "FORMAT": "jpg",
    "JPEG_QUALITY": 95,
    "SHOW_DATE": True,
    "SHOW_MUSIC": True,
    "SHOW_LOCATION": True,
    "FONT": "",
    "FONT_BOLD": "",
    "LATIN_FONT": "",
    "LATIN_FONT_BOLD": "",
    "WEIGHT": 400,
    "WEIGHT_BOLD": 700,
    "EMOJI_FONT": "",
}
CONFIG.update(read_json(os.path.join(CONF_DIR, "card.json")))

UA = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36"
IOS_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
IG_APP_ID = "936619743392459"
TWEMOJI = "https://cdn.jsdelivr.net/gh/jdecked/twemoji@15.1.0/assets/72x72/{}.png"
JST = timezone(timedelta(hours=9))
SOFTWARE = "igcard"
DEBUG = "--debug" in sys.argv

THEMES = {
    "dark": dict(bg="#000000", text="#f5f5f5", sub="#a8a8a8", tag="#e0f1ff", line="#262626", ph="#262626", dot="#3a3a3a", dotOn="#5465fb"),
    "light": dict(bg="#ffffff", text="#000000", sub="#737373", tag="#3846c9", line="#dbdbdb", ph="#efefef", dot="#dedfe4", dotOn="#5465fb"),
}


class Fail(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


NO_REDIRECT = urllib.request.build_opener(NoRedirect)


def http(url, headers=None, timeout=20, follow=True):
    h = {"User-Agent": UA}
    h.update(headers or {})
    req = urllib.request.Request(url, headers=h)
    try:
        r = (urllib.request.urlopen if follow else NO_REDIRECT.open)(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        if not follow and 300 <= e.code < 400:
            keep_cookies(e.headers)
            return e.code, e.headers.get("Location") or "", b""
        raise
    with r:
        keep_cookies(r.headers)
        return r.status, r.geturl(), r.read()


def keep_cookies(hdrs):
    try:
        lst = hdrs.get_all("Set-Cookie") or []
    except Exception:
        return
    if not lst:
        return
    jar = cookie_jar()
    if not jar:
        return
    changed = False
    for sc in lst:
        first = sc.split(";")[0]
        k, _, v = first.partition("=")
        k, v = k.strip(), v.strip()
        if not k or not v or v == '""' or re.search(r"max-age=0|expires=thu, 01[ -]jan[ -]1970", sc, re.I):
            continue
        if jar.get(k) != v:
            jar[k] = v
            changed = True
    if changed:
        try:
            with open(COOKIE_FILE, "w", encoding="utf-8") as f:
                f.write("; ".join(f"{k}={x}" for k, x in jar.items()) + "\n")
            os.chmod(COOKIE_FILE, 0o600)
        except Exception:
            pass


def cookie_jar():
    try:
        with open(COOKIE_FILE, encoding="utf-8") as f:
            v = f.read().strip()
    except Exception:
        return {}
    jar = {}
    if "sessionid=" in v and ";" in v:
        for part in v.split(";"):
            k, _, x = part.partition("=")
            if k.strip() and x.strip():
                jar[k.strip()] = x.strip()
    elif v:
        jar["sessionid"] = re.sub(r";.*$", "", re.sub(r"^.*sessionid=", "", v))
    sid = jar.get("sessionid")
    if not sid:
        return {}
    uid = urllib.parse.unquote(sid).split(":")[0]
    if "ds_user_id" not in jar and uid.isdigit():
        jar["ds_user_id"] = uid
    return jar


def cookie_header():
    jar = cookie_jar()
    return "; ".join(f"{k}={v}" for k, v in jar.items()) if jar else None


def shortcode_to_id(code):
    a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    n = 0
    for c in code[:11]:
        n = n * 64 + a.index(c)
    return str(n)


def find_url(text):
    m = re.search(r"https?://[^\s]*instagram\.com/[^\s]+", text or "")
    return m.group(0) if m else None


POST_RE = re.compile(r"instagram\.com/(?:[^/?#]+/)?(?:p|reels?|tv)/([A-Za-z0-9_-]+)")
BODY_RES = [
    re.compile(r'<meta[^>]+property="og:url"[^>]+content="[^"]*?/(?:p|reels?|tv)/([A-Za-z0-9_-]+)'),
    re.compile(r'<link[^>]+rel="canonical"[^>]+href="[^"]*?/(?:p|reels?|tv)/([A-Za-z0-9_-]+)'),
    re.compile(r'instagram\.com\\?/(?:p|reels?|tv)\\?/([A-Za-z0-9_-]{6,})'),
    re.compile(r'"shortcode"\s*:\s*"([A-Za-z0-9_-]{6,})"'),
]


def code_in_url(u):
    u = urllib.parse.unquote(urllib.parse.unquote(u or ""))
    m = POST_RE.search(u) or re.search(r"[?&]next=/(?:[^/?#&]+/)?(?:p|reels?|tv)/([A-Za-z0-9_-]+)", u)
    return m.group(1) if m else None


def resolve_share(url):
    tries = []
    c = cookie_header()
    for ua in (IOS_UA, UA):
        for ck in ([c] if c else []) + [None]:
            tries.append((ua, ck))
    last = ""
    for ua, ck in tries:
        cur = url
        for _ in range(6):
            h = {"User-Agent": ua, "Accept": "text/html,application/xhtml+xml", "Accept-Language": "ja-JP,ja;q=0.9"}
            if ck:
                h["Cookie"] = ck
            try:
                st, loc, body = http(cur, h, follow=False)
            except Exception as e:
                last = str(e)
                break
            if 300 <= st < 400 and loc:
                cur = urllib.parse.urljoin(cur, loc)
                code = code_in_url(cur)
                if DEBUG:
                    print(f"（共有リンク → {cur[:100]}）")
                if code:
                    return code
                continue
            text = body.decode("utf-8", "replace")
            for rx in BODY_RES:
                m = rx.search(text)
                if m:
                    if DEBUG:
                        print(f"（共有リンクのページから投稿を特定: {m.group(1)}）")
                    return m.group(1)
            last = f"{st}, {len(text)}文字"
            if DEBUG:
                print(f"（共有リンクのページに投稿が見つかりません: {last}）")
            break
    raise Fail("共有リンクから投稿を特定できませんでした" + (f"（{last}）" if last else "") + "\nInstagramアプリで「リンクをコピー」したURLか、ブラウザで開いたときのURLで試してください")


def resolve_code(url):
    if urllib.parse.urlparse(url).path.startswith("/share/"):
        return resolve_share(url)
    m = POST_RE.search(url)
    if not m:
        raise Fail("投稿のURLではありません（ストーリーやプロフィールは画像化できません）: " + url)
    return m.group(1)


def count_of(o):
    return o.get("count") if isinstance(o, dict) and isinstance(o.get("count"), int) else None


def best_src(srcset, src):
    best, bw = None, -1
    for part in (srcset or "").split(","):
        bits = part.strip().split()
        if not bits:
            continue
        w = int(re.sub(r"\D", "", bits[1]) or 0) if len(bits) > 1 else 0
        if w >= bw:
            bw, best = w, bits[0]
    return best or src


class EmbedDOM(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.image = None
        self.avatar = None
        self.username = ""
        self.verified = False
        self.cap = []
        self.cap_depth = None
        self.skip_depth = None
        self.user_depth = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        cls = (a.get("class") or "").split()
        if tag in ("br",):
            if self.cap_depth is not None and self.skip_depth is None:
                self.cap.append("\n")
            return
        if tag == "img":
            if ("EmbeddedMediaImage" in cls) and not self.image:
                self.image = best_src(a.get("srcset"), a.get("src"))
            if any(c in cls for c in ("AvatarImage",)) or (self.stack and "Avatar" in " ".join(self.stack[-1][1])):
                if not self.avatar:
                    self.avatar = best_src(a.get("srcset"), a.get("src"))
            return
        if tag in ("meta", "link", "input", "hr", "source"):
            return
        if "VerifiedSprite" in cls or "Verified" in cls:
            self.verified = True
        self.stack.append((tag, cls))
        d = len(self.stack)
        if "Caption" in cls and self.cap_depth is None:
            self.cap_depth = d
        elif self.cap_depth is not None and self.skip_depth is None and ("CaptionUsername" in cls or "CaptionComments" in cls):
            self.skip_depth = d
        if ("UsernameText" in cls or "Username" in cls) and not self.username and self.user_depth is None:
            self.user_depth = d

    def handle_endtag(self, tag):
        if tag in ("br", "img", "meta", "link", "input", "hr", "source"):
            return
        d = len(self.stack)
        if d == 0:
            return
        if self.skip_depth == d:
            self.skip_depth = None
        if self.cap_depth == d:
            self.cap_depth = -1
        if self.user_depth == d:
            self.user_depth = None
        self.stack.pop()

    def handle_data(self, data):
        if self.user_depth is not None and not self.username:
            self.username = data.strip()
        if self.cap_depth not in (None, -1) and self.skip_depth is None:
            self.cap.append(data)


def parse_embed(text):
    for m in re.finditer(r'"contextJSON":("(?:\\.|[^"\\])*")', text):
        try:
            ctx = json.loads(json.loads(m.group(1)))
            sm = ((ctx or {}).get("gql_data") or {}).get("shortcode_media")
            if not sm:
                continue
            kids = ((sm.get("edge_sidecar_to_children") or {}).get("edges")) or []
            first = kids[0]["node"] if kids else sm
            caps = ((sm.get("edge_media_to_caption") or {}).get("edges")) or []
            owner = sm.get("owner") or {}
            mi = sm.get("clips_music_attribution_info") or {}
            likes = count_of(sm.get("edge_liked_by"))
            if likes is None:
                likes = count_of(sm.get("edge_media_preview_like"))
            comments = count_of(sm.get("edge_media_to_comment"))
            if comments is None:
                comments = count_of(sm.get("edge_media_to_parent_comment"))
            return {
                "username": owner.get("username") or "",
                "verified": bool(owner.get("is_verified")),
                "avatar": owner.get("profile_pic_url"),
                "image": first.get("display_url") or sm.get("display_url") or sm.get("thumbnail_src"),
                "count": len(kids) if kids else 1,
                "caption": caps[0]["node"].get("text", "") if caps else "",
                "timestamp": sm.get("taken_at_timestamp"),
                "likes": likes,
                "comments": comments,
                "location": (sm.get("location") or {}).get("name"),
                "music": {"artist": mi.get("artist_name") or "", "title": mi.get("song_name") or ""} if (mi.get("artist_name") or mi.get("song_name")) else None,
            }
        except Exception:
            continue
    p = EmbedDOM()
    try:
        p.feed(text)
    except Exception:
        pass
    cap = re.sub(r"[ \t]+\n", "\n", "".join(p.cap)).strip()
    if not p.image and not cap:
        return {}
    return {"username": p.username, "verified": p.verified, "avatar": p.avatar, "image": p.image, "caption": cap}


def fetch_embed(code):
    last = None
    for ua in (IOS_UA, UA):
        for kind in ("embed/captioned/", "embed/"):
            try:
                _, _, body = http(f"https://www.instagram.com/p/{code}/{kind}", {"User-Agent": ua, "Accept": "text/html", "Accept-Language": "ja-JP,ja;q=0.9"})
                text = body.decode("utf-8", "replace")
                got = parse_embed(text)
                if DEBUG:
                    print(f"（embed {kind} {'iPhone' if ua == IOS_UA else 'Android'}: {len(text)}文字, 画像{'あり' if got.get('image') else 'なし'}）")
                if got.get("image"):
                    return got, None
                last = last or got
            except Exception as e:
                if DEBUG:
                    print(f"（embed {kind} の取得に失敗: {e}）")
    return last or {}, "埋め込みページに画像がありません"


def fetch_page(code):
    c = cookie_header()
    try:
        _, _, body = http(f"https://www.instagram.com/p/{code}/", {"User-Agent": IOS_UA, "Accept": "text/html", "Accept-Language": "ja-JP,ja;q=0.9", "Cookie": c or ""})
    except Exception as e:
        if DEBUG:
            print(f"（投稿ページの取得に失敗: {e}）")
        return {}
    text = body.decode("utf-8", "replace")
    meta = {}
    for m in re.finditer(r'<meta[^>]+(?:property|name)="(og:[a-z:]+)"[^>]+content="([^"]*)"', text):
        meta.setdefault(m.group(1), html.unescape(m.group(2)))
    out = {}
    if meta.get("og:image"):
        out["image"] = meta["og:image"]
    t = meta.get("og:title") or ""
    m = re.match(r"^(.*?) on Instagram|^(.*?)さんのInstagram", t)
    m2 = re.search(r"\(@([A-Za-z0-9._]+)\)", t) or re.search(r'"username":"([A-Za-z0-9._]+)"', text)
    if m2:
        out["username"] = m2.group(1)
    d = meta.get("og:description") or ""
    m3 = re.search(r'[:：]\s*[「"“](.*)[」"”]\s*$', d, re.S)
    if m3:
        out["caption"] = m3.group(1)
    if DEBUG:
        print(f"（投稿ページ: {len(text)}文字, 画像{'あり' if out.get('image') else 'なし'}）")
    return out


def best_candidate(node):
    c = sorted(((node.get("image_versions2") or {}).get("candidates") or []), key=lambda x: x.get("width") or 0, reverse=True)
    return c[0]["url"] if c else None


def num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def count_fields(o, path="", out=None):
    out = [] if out is None else out
    if isinstance(o, dict):
        for k, v in o.items():
            p = f"{path}.{k}" if path else k
            if isinstance(v, (dict, list)):
                if k not in ("image_versions2", "video_versions", "carousel_media", "candidates", "caption", "comments", "preview_comments"):
                    count_fields(v, p, out)
            elif re.search(r"count|repost|share|send|forward", k, re.I):
                out.append((p, v))
    elif isinstance(o, list):
        for i, v in enumerate(o[:3]):
            count_fields(v, f"{path}[{i}]", out)
    return out


def parse_info(j):
    it = (j.get("items") or [None])[0]
    if not it:
        return {}
    music = None
    mi = ((it.get("music_metadata") or {}).get("music_info")) or ((it.get("clips_metadata") or {}).get("music_info")) or {}
    ai = mi.get("music_asset_info") or {}
    if ai.get("display_artist") or ai.get("title"):
        music = {"artist": ai.get("display_artist") or "", "title": ai.get("title") or ""}
    else:
        os_ = (it.get("clips_metadata") or {}).get("original_sound_info") or {}
        if os_.get("original_audio_title"):
            music = {"artist": (os_.get("ig_artist") or {}).get("username") or "", "title": os_["original_audio_title"]}
    user = it.get("user") or {}
    kids = it.get("carousel_media") or []
    first = kids[0] if kids else it
    hd = (user.get("hd_profile_pic_url_info") or {}).get("url")
    return {
        "username": user.get("username"),
        "verified": user.get("is_verified"),
        "avatar": hd or user.get("profile_pic_url"),
        "image": best_candidate(first) or best_candidate(it),
        "caption": (it.get("caption") or {}).get("text") if it.get("caption") else None,
        "timestamp": num(it.get("taken_at")),
        "likes": num(it.get("like_count")),
        "comments": num(it.get("comment_count")),
        "count": num(it.get("carousel_media_count")),
        "music": music,
        "location": (it.get("location") or {}).get("name"),
    }


INFO_SOURCES = [
    ("web", "https://www.instagram.com/api/v1/media/{}/info/", {
        "X-IG-App-ID": IG_APP_ID,
        "X-Requested-With": "XMLHttpRequest",
        "X-ASBD-ID": "129477",
        "X-IG-WWW-Claim": "0",
        "Accept": "application/json",
        "Accept-Language": "ja-JP,ja;q=0.9",
        "Sec-Fetch-Site": "same-origin",
        "Sec-Fetch-Mode": "cors",
        "Sec-Fetch-Dest": "empty",
        "Referer": "https://www.instagram.com/",
    }),
]


def fetch_info(code):
    c = cookie_header()
    if not c:
        return {}, "未ログイン"
    mid = shortcode_to_id(code)
    info, err = {}, None
    for name, url, hd in INFO_SOURCES:
        try:
            h = dict(hd)
            h["Cookie"] = c
            csrf = cookie_jar().get("csrftoken")
            if csrf and "www." in url:
                h["X-CSRFToken"] = csrf
            try:
                st, loc, body = http(url.format(mid), h, follow=False)
            except urllib.error.HTTPError as e:
                if e.code == 429:
                    raise Exception("Instagramの回数制限（429）。しばらくおいてから試してください")
                if e.code in (401, 403):
                    raise Exception(f"ログインが無効です（{e.code}）。igsave --login で登録し直してください")
                raise Exception(f"取得に失敗しました（{e.code}）")
            if 300 <= st < 400:
                if re.search(r"challenge|checkpoint|suspended", loc):
                    raise Exception("Instagramから本人確認を求められています。ブラウザでInstagramを開いて確認を済ませてください")
                raise Exception(f"ログインが無効です（{st} → {loc[:60]}）。igsave --login で登録し直してください")
            raw = body.decode("utf-8", "replace")
            try:
                j = json.loads(raw)
            except Exception:
                head = re.sub(r"\s+", " ", raw[:120])
                raise Exception(f"想定外の応答です（{st}, {len(raw)}文字: {head}）")
            if j.get("require_login"):
                raise Exception("ログイン切れ。igsave --login で登録し直してください")
            if DEBUG:
                it = (j.get("items") or [{}])[0]
                print(f"— API の数値項目（{name}）—")
                for k, v in count_fields(it):
                    print(f"  {k}: {v}")
                print("———")
            got = parse_info(j)
            for k, v in got.items():
                if v is not None and info.get(k) is None:
                    info[k] = v
        except Exception as e:
            if DEBUG:
                print(f"（{name} の取得に失敗: {e}）")
            if not info:
                err = str(e)
    return info, (None if info else err)


def fetch_post(code):
    post, eerr = fetch_embed(code)
    info, err = fetch_info(code)
    for k, v in info.items():
        if v is not None:
            post[k] = v
    if not post.get("image"):
        for k, v in fetch_page(code).items():
            if v and not post.get(k):
                post[k] = v
    if not post.get("image"):
        raise Fail("投稿データを取得できませんでした（非公開・削除済み・埋め込み不可の可能性）" + (f"\n詳細: {err}" if err else "") + "\n（igcard URL --debug で詳しい状況を表示できます）")
    return post, err


def load_image(url):
    if not url:
        return None
    try:
        _, _, b = http(url, {"Referer": "https://www.instagram.com/"})
        im = Image.open(io.BytesIO(b))
        im.load()
        return im.convert("RGBA")
    except Exception:
        return None


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


def tokens(d):
    return re.findall(r"[MmLlHhVvCcSsQqTtAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?", d)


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


def icon_shapes(name, color):
    s = lambda d: ("path", d, None, color, 2)
    if name == "heart":
        return [s("M16.79 3.5c-1.9 0-3.6 1.04-4.79 2.72C10.81 4.54 9.11 3.5 7.21 3.5 4.33 3.5 2 5.93 2 8.93c0 5.32 8.05 10.97 9.4 11.87.37.25.83.25 1.2 0C13.95 19.9 22 14.25 22 8.93 22 5.93 19.67 3.5 16.79 3.5z")]
    if name == "comment":
        return [s("M20.66 16.94A9.5 9.5 0 1 0 17.06 20.56L21.5 21.5z")]
    if name == "repost":
        return [s("M8 18.5h4.5c3.287 0 4.931 0 6.038-.908q.304-.25.554-.554C20 15.93 20 14.288 20 11m-4-5.5h-4.5c-3.287 0-4.931 0-6.038.908a4 4 0 0 0-.554.554C4 8.07 4 9.712 4 13"), s("M13.5 2S17 4.578 17 5.5S13.5 9 13.5 9m-3 6S7 17.578 7 18.5s3.5 3.5 3.5 3.5")]
    if name == "share":
        return [("evenodd", "M19.5 2a3.5 3.5 0 0 1 3.031 5.25l-7.5 12.99a3.5 3.5 0 0 1-6.41-.842l-1.768-6.594l-4.828-4.83A3.5 3.5 0 0 1 4.5 2zm-15 2a1.5 1.5 0 0 0-1.06 2.56l4.474 4.475l6.977-4.028a1 1 0 0 1 1 1.732l-6.977 4.029l1.638 6.11a1.5 1.5 0 0 0 2.747.361l7.5-12.989A1.5 1.5 0 0 0 19.5 4z", color)]
    if name == "save":
        return [s("M20 21L12 13.44L4 21L4 3L20 3L20 21Z")]
    if name == "music":
        return [s("M9 18V5l12-2v13"), ("circle", 6, 18, 3, color, color, 2), ("circle", 18, 16, 3, color, color, 2)]
    if name == "verified":
        pts = []
        for i in range(240):
            t = 2 * math.pi * i / 240
            r = 10.7 * (1 - 0.06 * math.cos(12 * t))
            pts.append(f"{12 + r * math.cos(t):.2f} {12 + r * math.sin(t):.2f}")
        return [("path", "M" + " L".join(pts) + "Z", rgb("#0095f6"), None, 0), ("path", "M7.6 12.3l3 3 5.8-6.1", None, (255, 255, 255, 255), 2.1)]
    return []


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
            os.path.join(FONT_DIR, "*.tt[fc]"), os.path.join(FONT_DIR, "*.otf"),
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


TAG_RE = re.compile(r"([#＃][^\s#＃@&<>.,!?、。！？「」()（）]+)|(@[A-Za-z0-9._]+)")
NO_START = set("、。，．,.)）」』】〕〉》］｝!?！？ーぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶ・：；:;…‥〜～")


class Card:
    def __init__(self, post, image, avatar):
        self.p = post
        self.image = image
        self.avatar = avatar
        self.c = {k: rgb(v) for k, v in THEMES.get(CONFIG["THEME"], THEMES["light"]).items()}
        self.fonts = Fonts()
        self.emoji = Emoji(self.fonts)
        self.W = CONFIG["CARD_WIDTH"]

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

    def layout(self, S):
        p, c = self.p, self.c
        W = self.W * S
        L = {}
        L["S"] = S
        fs_un, fs_sub = 14 * S, 12 * S
        a, d = self.fonts.metrics(fs_un)
        L["un_h"] = a + d
        sub = None
        if CONFIG["SHOW_MUSIC"] and p.get("music") and (p["music"].get("artist") or p["music"].get("title")):
            sub = ("music", " · ".join(x for x in (p["music"].get("artist"), p["music"].get("title")) if x))
        elif CONFIG["SHOW_LOCATION"] and p.get("location"):
            sub = ("loc", p["location"])
        L["sub"] = sub
        a2, d2 = self.fonts.metrics(fs_sub)
        L["sub_h"] = (a2 + d2 + 2 * S) if sub else 0
        names_h = L["un_h"] + L["sub_h"]
        L["hd_h"] = max(32 * S, names_h) + 20 * S
        mh = 0
        if self.image:
            mh = round(W * self.image.height / self.image.width)
        L["media_h"] = mh
        L["dots_h"] = 18 * S if (p.get("count") or 1) > 1 else 0
        L["bar_h"] = 40 * S
        fs = CONFIG["FONT_SIZE"] * S
        lh = fs * float(CONFIG["LINE_HEIGHT"])
        L["fs"], L["lh"] = fs, lh
        L["cap"] = []
        if p.get("caption"):
            cap = p["caption"].replace("\r\n", "\n")
            cols = [c["text"]] * len(cap)
            for m in TAG_RE.finditer(cap):
                for k in range(m.start(), m.end()):
                    cols[k] = c["tag"]
            segs = [(p.get("username") or "", "bold", c["text"]), (" ", "reg", c["text"]), (cap, "reg", cols)]
            atoms = self.atoms(segs, fs)
            if len(atoms) >= 2 and atoms[1]["t"] == "wd" and atoms[0]["t"] == "wd":
                atoms[0]["pieces"] += atoms[1]["pieces"]
                atoms[0]["w"] += atoms[1]["w"]
                del atoms[1]
            L["cap"] = self.wrap(atoms, W - 24 * S, fs)
        L["cap_h"] = (8 * S + lh * len(L["cap"])) if L["cap"] else 0
        L["date"] = datetime.fromtimestamp(p["timestamp"], JST).strftime("%Y/%m/%d %H:%M") if CONFIG["SHOW_DATE"] and p.get("timestamp") else None
        a3, d3 = self.fonts.metrics(12 * S)
        L["date_h"] = (6 * S + a3 + d3) if L["date"] else 0
        L["H"] = int(math.ceil(L["hd_h"] + mh + L["dots_h"] + L["bar_h"] + L["cap_h"] + L["date_h"] + 12 * S))
        L["W"] = int(round(W))
        return L

    def render(self):
        S = float(CONFIG["MAX_SCALE"])
        L = self.layout(S)
        limit = 16000000
        if L["W"] * L["H"] > limit:
            S = min(S, math.sqrt(limit / ((L["W"] / S) * (L["H"] / S))))
            L = self.layout(S)
        p, c = self.p, self.c
        im = Image.new("RGBA", (L["W"], L["H"]), c["bg"])
        dr = ImageDraw.Draw(im)
        y = 0.0
        av = int(round(32 * S))
        ay = int(round(y + (L["hd_h"] - 32 * S) / 2))
        ax = int(round(12 * S))
        mask = Image.new("L", (av * 4, av * 4), 0)
        ImageDraw.Draw(mask).ellipse([0, 0, av * 4 - 1, av * 4 - 1], fill=255)
        mask = mask.resize((av, av), Image.LANCZOS)
        if self.avatar:
            a = self.avatar
            side = min(a.width, a.height)
            a = a.crop(((a.width - side) // 2, (a.height - side) // 2, (a.width - side) // 2 + side, (a.height - side) // 2 + side)).resize((av, av), Image.LANCZOS)
        else:
            a = Image.new("RGBA", (av, av), c["ph"])
        circ = Image.new("RGBA", (av, av), (0, 0, 0, 0))
        circ.paste(a, (0, 0), mask)
        ring = Image.new("RGBA", (av * 4, av * 4), (0, 0, 0, 0))
        ImageDraw.Draw(ring).ellipse([0, 0, av * 4 - 1, av * 4 - 1], outline=c["line"], width=max(1, int(round(S * 4))))
        circ.alpha_composite(ring.resize((av, av), Image.LANCZOS))
        im.alpha_composite(circ, (ax, ay))
        nx = 12 * S + 32 * S + 10 * S
        ny = (L["hd_h"] - (L["un_h"] + L["sub_h"])) / 2
        fs_un = 14 * S
        a1, d1 = self.fonts.metrics(fs_un)
        uname = p.get("username") or ""
        ex = self.draw_text(dr, im, nx, ny + a1, uname, "bold", fs_un, c["text"])
        if p.get("verified"):
            vb = draw_icon(14 * S, icon_shapes("verified", None))
            im.alpha_composite(vb, (int(round(ex + 4 * S)), int(round(ny + L["un_h"] / 2 - vb.height / 2))))
        if L["sub"]:
            fs_sub = 12 * S
            a2, d2 = self.fonts.metrics(fs_sub)
            sy = ny + L["un_h"] + 2 * S
            sx = nx
            maxw = (self.W - 70) * S
            if L["sub"][0] == "music":
                mi = draw_icon(12 * S, icon_shapes("music", c["text"]))
                im.alpha_composite(mi, (int(round(sx)), int(round(sy + (a2 + d2) / 2 - mi.height / 2))))
                sx += 16 * S
                maxw -= 16 * S
            t = self.ellipsize(L["sub"][1], "reg", fs_sub, maxw)
            sub_atoms = self.atoms([(t, "reg", c["text"])], fs_sub)
            line = []
            xx = 0.0
            spw = self.fonts.width(" ", "reg", fs_sub)
            for at in sub_atoms:
                if at["t"] == "br":
                    continue
                line.append((at, xx))
                xx += spw if at["t"] == "sp" else at["w"]
            self.draw_lines(im, dr, [line], sx, sy, fs_sub, a2 + d2)
        y = L["hd_h"]
        if self.image:
            m = self.image.resize((L["W"], L["media_h"]), Image.LANCZOS)
            im.alpha_composite(m, (0, int(round(y))))
        y += L["media_h"]
        cnt = int(p.get("count") or 1)
        if cnt > 1:
            sizes = [6] * cnt if cnt <= 5 else [6, 6, 6, 4, 2]
            total = 10 * len(sizes) * S
            dx = (L["W"] - total) / 2
            cy = y + 12 * S + 3 * S
            for i, dsz in enumerate(sizes):
                cx = dx + (i * 10 + 5) * S
                r = dsz * S / 2
                col = c["dotOn"] if i == 0 else c["dot"]
                big = Image.new("RGBA", (int(r * 8) + 8, int(r * 8) + 8), (0, 0, 0, 0))
                ImageDraw.Draw(big).ellipse([4, 4, 4 + r * 8, 4 + r * 8], fill=col)
                sm = big.resize((max(1, big.width // 4), max(1, big.height // 4)), Image.LANCZOS)
                im.alpha_composite(sm, (int(round(cx - sm.width / 2)), int(round(cy - sm.height / 2))))
            y += L["dots_h"]
        bx = 12 * S
        by = y + 10 * S
        isz = 24 * S
        fs_c = 14 * S
        a4, d4 = self.fonts.metrics(fs_c)
        for name, n in (("heart", p.get("likes")), ("comment", p.get("comments")), ("repost", None), ("share", None)):
            ic = draw_icon(isz, icon_shapes(name, c["text"]))
            im.alpha_composite(ic, (int(round(bx)), int(round(by))))
            bx += isz
            if isinstance(n, (int, float)):
                bx += 5 * S
                bx = self.draw_text(dr, im, bx, by + isz / 2 + (a4 - d4) / 2, fmt_count(n), "bold", fs_c, c["text"]) + 1 * S
            bx += 14 * S
        sv = draw_icon(isz, icon_shapes("save", c["text"]))
        im.alpha_composite(sv, (int(round(L["W"] - 12 * S - sv.width)), int(round(by))))
        y += L["bar_h"]
        if L["cap"]:
            y = self.draw_lines(im, dr, L["cap"], 12 * S, y + 6 * S, L["fs"], L["lh"]) + 2 * S
        if L["date"]:
            fs_d = 12 * S
            a5, d5 = self.fonts.metrics(fs_d)
            self.draw_text(dr, im, 12 * S, y + 6 * S + a5, L["date"], "reg", fs_d, c["sub"])
        return im.convert("RGB")


def fmt_count(n):
    t = lambda x: f"{math.floor(x * 10) / 10:.1f}".rstrip("0").rstrip(".")
    if n >= 1e8:
        return t(n / 1e8) + "億"
    if n >= 1e4:
        return t(n / 1e4) + "万"
    return f"{int(n):,}"


def jpeg():
    return str(CONFIG["FORMAT"]).lower() in ("jpg", "jpeg")


def file_path(p):
    d = datetime.fromtimestamp(p["timestamp"], JST) if p.get("timestamp") else datetime.now(JST)
    user = re.sub(r'[\\/:*?"<>|\s]', "_", p.get("username") or "instagram")
    base = f"{user}_{d.strftime('%Y%m%d_%H%M%S')}"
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


def clipboard():
    if not shutil.which("termux-clipboard-get"):
        return ""
    try:
        return subprocess.run(["termux-clipboard-get"], stdout=subprocess.PIPE, text=True, timeout=5).stdout.strip()
    except Exception:
        return ""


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
    text = " ".join(args).strip() or clipboard()
    url = find_url(text)
    if not url:
        raise Fail("InstagramのURLが見つかりませんでした")
    print("━━━━ Instagram画像化 ━━━━")
    print(url, "\n")
    code = resolve_code(url)
    print("取得中…")
    post, err = fetch_post(code)
    if err:
        print(f"（ログイン情報なしで作成します: {err}。再投稿数・楽曲・日時が出ないことがあります）")
    image = load_image(post.get("image"))
    if image is None:
        raise Fail("画像のダウンロードに失敗しました")
    avatar = load_image(post.get("avatar"))
    print("画像を作成中…")
    out_im = Card(post, image, avatar).render()
    os.makedirs(CONFIG["SAVE_DIR"], exist_ok=True)
    out = file_path(post)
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
IGCARD_EOF

cat > "$PREFIX/bin/igcard" <<'CMD_EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec python "$HOME/shortcuts/apps/instagram/igcard.py" "$@"
CMD_EOF
chmod +x "$PREFIX/bin/igcard"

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

echo ""
echo "✅ セットアップ完了"
echo "・Instagramアプリで「共有 → Termux」を選ぶと、1:保存 / 2:画像化 / 3:両方 を選べます"
echo "・igcard <URL> / igcard（クリップボードのURL）/ igcard <URL> --dark でも作成できます"
echo "・JPGで保存します。PNGにしたいときは igcard <URL> --png"
if [ ! -s "$HOME/.igsave/cookie.txt" ]; then
  echo "・ログインなしでも作れますが、楽曲・日時を入れるには igsave のセットアップ（sessionid の登録）が必要です"
fi
