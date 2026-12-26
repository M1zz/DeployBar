#!/usr/bin/env python3
"""스토어 영상 둘을 만든다. 앱 미리보기(스크린샷 맨 앞)와 검색 결과. 앱 코드는 건드리지 않는다.

  store_video.py build <장면>             앱을 시뮬레이터용으로 빌드해 캐시에 .app 만 남긴다(찌꺼기는 지운다)
  store_video.py record <장면> [--dump]   설치된 앱을 움직이며 녹화한다. --dump 는 화면에 있는 단추 이름을 찍는다
  store_video.py make <장면>              녹화본으로 두 영상을 만든다
  store_video.py install <장면>           다 본 영상을 앱 레포에 넣는다
      <앱>/docs/screenshots/preview/<로케일>/app-preview.mp4   886x1920(가로 앱은 1920x886), 15~30초
      <앱>/docs/screenshots/creative/<로케일>/search.mp4       3840x2560, 5~30초
  store_video.py fit <장면> [로케일]      검색 결과 그림에서 폰 화면 자리만 찾아 본다
  store_video.py langs <장면>             영어 말고 찍을 스토어 로케일(deploy.env 의 LOCALES)과 앱 언어

record · make · install 뒤에 --lang <로케일> 을 붙이면 그 언어로 한다(없으면 영어). 장면은 영어로 한 번만 적는다:
  단추 이름은 앱에 든 번역에서 그 언어 글을 찾아 누르고, 아랍어는 가로 자리를 뒤집는다.
  args · env · prepare 의 {lang} {region} 은 그 언어(de)와 지역(de_DE)으로, {word} 는 "words" 의 그 언어 글로 바뀐다. "langs": {"ja": {…}} 로 그 언어만 달리 할 수 있다.

install 전까지는 ~/Library/Caches/store-video/out/<장면>/ 에 있다.
장면은 plays/<이름>.json: root(앱 폴더) · project · scheme · bundle · lang(앱 언어) · locales(스토어 로케일들)
                        · args · env · grant(권한) · fresh(새로 깔기) · prepare(예시 데이터 명령) · setup · steps  (동작은 Runner/Play.swift)

검색 결과 영상의 글 · 바탕 · 기기 그림은 앱의 make_creative_assets.py 가 그린 search.png 와 같다. 폰 화면만 움직인다.
"""
import atexit, fcntl, importlib.util, json, os, pathlib, plistlib, re, shutil, subprocess, sys, tempfile, threading

VENV = pathlib.Path.home() / "Library/Caches/store-video/venv"      # numpy · pillow 는 여기에만 깐다
if pathlib.Path(sys.prefix) != VENV:
    if not (VENV / "bin/python").exists():
        subprocess.run([sys.executable, "-m", "venv", VENV], check=True)
        subprocess.run([VENV / "bin/pip", "-q", "install", "numpy", "pillow"], check=True)
    os.execv(VENV / "bin/python", [str(VENV / "bin/python"), *sys.argv])

sys.dont_write_bytecode = True      # 남의 레포에 __pycache__ 를 남기지 않는다
import numpy as np
from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
DD = pathlib.Path(os.environ.get("STORE_VIDEO_DD", pathlib.Path.home() / "Library/Caches/store-video"))
HEAVY = pathlib.Path.home() / ".claude/locks/heavy.lock"
APPS = DD / "apps"
DEVICE = os.environ.get("DEVICE", "")      # 비우면 녹화 전용 기기를 쓴다(없으면 만든다)
BT709 = "setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709"
ENCODE = ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-profile:v", "high", "-r", "30",
          "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
          "-c:a", "aac", "-b:a", "64k", "-movflags", "+faststart"]
SILENCE = ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo"]


def scratch():
    """끝나면 스스로 지워지는 작업 폴더. 녹화 원본이 커서 남겨 두면 디스크를 채운다."""
    d = pathlib.Path(tempfile.mkdtemp(prefix="store-video-")); atexit.register(shutil.rmtree, d, ignore_errors=True); return d


def sh(*cmd, **kw):
    return subprocess.run([str(c) for c in cmd], check=kw.pop("check", True), capture_output=True, text=True, **kw)


LANG = sys.argv[sys.argv.index("--lang") + 1] if "--lang" in sys.argv else ""      # 스토어 로케일(de-DE). 비면 영어
REGION = {"ko": "ko_KR", "ja": "ja_JP", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "en-GB": "en_GB", "ar": "ar_SA", "cs": "cs_CZ", "da": "da_DK",
          "el": "el_GR", "nb": "nb_NO", "sv": "sv_SE", "vi": "vi_VN", "pt-BR": "pt_BR", "pt-PT": "pt_PT", "es-MX": "es_MX", "en": "en_US"}


def load(name):
    path = pathlib.Path(name) if name.endswith(".json") else HERE / "plays" / f"{name}.json"
    play = json.loads(path.read_text())
    play["root"] = pathlib.Path(play["root"]).expanduser()
    play["out"] = DD / "out" / path.stem      # 보고 나서 install 로 레포에 넣는다
    if LANG:
        play["lang"] = lang = lproj(path.stem, LANG)
        play["locale"], play["locales"] = REGION.get(lang) or f"{lang}_{lang.upper()}", [LANG]
        play |= play.get("langs", {}).get(lang, {})
    fill = lambda x: x.replace("{lang}", play.get("lang", "en")).replace("{region}", play.get("locale", "en_US")).replace("{word}", play.get("words", {}).get(play.get("lang", "en"), "")) if isinstance(x, str) else x
    play["args"] = [fill(x) for x in play.get("args", [])]
    play["env"] = {k: fill(v) for k, v in play.get("env", {}).items()}
    if "prepare" in play: play["prepare"] = fill(play["prepare"])
    for k in ("setup", "steps"): play[k] = [[fill(x) for x in s] for s in play.get(k, [])]
    return path, play


def lproj(stem, locale):
    """스토어 로케일(de-DE) → 앱에 든 번역 폴더 이름(de)"""
    have = {p.stem for p in (APPS / f"{stem}.app").glob("*.lproj")}
    if not have: sys.exit(f"먼저 빌드한다: store_video.py build {stem}")
    have.add("ko")      # 한국어가 원본인 앱은 번역 폴더가 없기도 하다
    want = [locale, "nb" if locale == "no" else locale.split("-")[0], *(["pt-BR"] if locale.startswith("pt") else [])]
    return next((w for w in want if w in have), None) or sys.exit(f"{stem} 앱에 {locale} 번역이 없다: {sorted(have)}")


def store_locales(play):
    text = next((d / "deploy.env").read_text() for d in (play["root"], play["root"].parent) if (d / "deploy.env").exists())
    return re.split(r"[\s,]+", re.search(r"^\s*(?:export\s+)?LOCALES=[\"']?([^\"'\n#]*)", text, re.M)[1].strip())


def translate(app, lang):
    """영어 단추 이름 → 그 언어 이름들. 앱에 든 번역(.strings)에서 찾는다. "4 items" 처럼 수가 든 글은 틀(%lld items)로 맞춘다."""
    def read(f):
        try: return {k: v for k, v in plistlib.loads(f.read_bytes()).items() if isinstance(v, str)}
        except Exception: return {}
    def plurals(f):
        try: d = plistlib.loads(f.read_bytes())
        except Exception: return {}
        return {k: [x.replace("%arg", "%lld") for s in v.values() if isinstance(s, dict) for n, x in s.items() if n in ("zero", "one", "two", "few", "many", "other")]
                for k, v in d.items() if isinstance(v, dict)}
    pairs, slot = [], re.compile(r"%(?:(\d+)\$)?(?:@|l*[du]|\.?\d*f)")
    for folder in {p.parent for p in [app, *app.rglob("*.lproj")] if p.suffix == ".lproj"}:
        en, to = folder / "en.lproj", folder / f"{lang}.lproj"
        for n in {f.name for d in (en, to) for f in d.glob("*.strings")}:
            a, b = read(en / n), read(to / n)      # 원본 언어의 글은 곧 열쇠라 번역 파일에 없다
            pairs += [(a.get(k, k), b.get(k, k)) for k in {*a, *b} if k in b or lang == "ko" and re.search("[가-힣]", k)]
        for n in {f.name for f in en.glob("*.stringsdict")}:      # 단수 · 복수가 없는 말(일본어 등)은 보통 번역 파일에 있다
            a, plain = plurals(en / n), read(to / n[:-4])
            b = plurals(to / n) | {k: [plain[k]] for k in a if k in plain}
            pairs += [(x, y) for k in b for x in a.get(k, []) for y in b[k]]
    def one(name):
        got = [b for a, b in pairs if a == name]
        for a, b in pairs if not got else []:
            if not slot.search(a) or len(slot.sub("", a).strip()) < 3: continue
            m = re.fullmatch("(.+?)".join(re.escape(x) for x in slot.split(a)[::2]), name)
            if not m: continue
            n = iter(range(99)); got.append(slot.sub(lambda s: m[int(s[1]) if s[1] else next(n) + 1], b))
        return list(dict.fromkeys(got))
    def find(name):
        got = one(name)
        if not got and ", " in name:      # 제목과 설명이 한 단추면 이름이 ", " 로 이어진다
            parts = [one(p) for p in name.split(", ", 1)]
            if all(parts): got = [f"{a}, {b}" for a in parts[0] for b in parts[1]]
        return got
    return find


def localize(play, app):
    """영어로 적은 장면을 그 언어로 옮긴다."""
    lang, missing = play["lang"], []
    find, flip = translate(app, lang), lang == "ar" and not play.get("noflip")
    def step(s):
        s = list(s)
        if s[0] == "tap":
            got = find(s[1])
            if not got: missing.append(s[1])
            s[1] = [*got, s[1]]
        elif flip and s[0] in ("at", "double", "hold"): s[1] = 1 - s[1]
        elif flip and s[0] == "drag": s[1], s[3] = 1 - s[1], 1 - s[3]
        return s
    for k in ("setup", "steps"): play[k] = [step(s) for s in play.get(k, [])]
    if missing: print("번역을 못 찾아 영어 이름으로 찾는다:", missing)


def raw(play):
    return play["out"] / "raw" / play.get("lang", "en") / "demo.mp4"


def device(kind="iPhone-16-Pro-Max"):
    """녹화 전용 시뮬레이터(장면의 "device" 로 아이패드를 고른다). 다른 세션이 쓰는 기기에 끼어들지 않는다."""
    global DEVICE
    if not DEVICE:
        name = "Store Video (무음)" if kind.startswith("iPhone") else f"Store Video {kind} (무음)"
        found = [d["udid"] for ds in json.loads(sh("xcrun", "simctl", "list", "devices", "-j").stdout)["devices"].values() for d in ds if d["name"] == name]
        DEVICE = found[0] if found else sh("xcrun", "simctl", "create", name, f"com.apple.CoreSimulator.SimDeviceType.{kind}").stdout.strip()
        if not found:             # 허용 창 등 시스템 글도 영어로
            sh("xcrun", "simctl", "bootstatus", DEVICE, "-b")
            for k, v in (("AppleLanguages", ["-array", "en"]), ("AppleLocale", ["en_US"])):
                sh("xcrun", "simctl", "spawn", DEVICE, "defaults", "write", ".GlobalPreferences", k, *v)
            sh("xcrun", "simctl", "spawn", DEVICE, "defaults", "write", "com.apple.keyboard.preferences", "DidShowContinuousPathIntroduction", "-bool", "YES")
            sh("xcrun", "simctl", "shutdown", DEVICE)
    return DEVICE


class Quiet:
    """녹화하는 동안 앱 소리가 맥 스피커로 나가지 않게 한다. 맥 음량은 건드리지 않는다.
    앱에 끼운 silence.dylib 가 출력을 0 으로 지우고, 그게 안 듣는데 소리가 나면 그 앱을 바로 끈다. 끝나면 늘 앱을 끈다."""

    def __init__(self, bundle, tmp):
        self.bundle, self.log, self.leaked = bundle, tmp / "silence.log", False
        self.dylib, speaking = DD / "silence.dylib", DD / "speaking"
        src = HERE / "Silence"
        if not self.dylib.exists() or self.dylib.stat().st_mtime < (src / "silence.m").stat().st_mtime:
            sh("xcrun", "--sdk", "iphonesimulator", "clang", "-target", "arm64-apple-ios17.0-simulator", "-fmodules", "-fobjc-arc",
               "-dynamiclib", "-Wno-deprecated-declarations", "-o", self.dylib, src / "silence.m")
            sh("codesign", "-f", "-s", "-", self.dylib)
        if not speaking.exists(): sh("clang", "-framework", "CoreAudio", "-o", speaking, src / "speaking.c")
        self.speaking = speaking

    env = property(lambda self: {"DYLD_INSERT_LIBRARIES": str(self.dylib), "SILENCE_LOG": str(self.log)})

    def __enter__(self):
        self.proc = subprocess.Popen([str(self.speaking)], stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self.watch, daemon=True).start()
        return self

    def watch(self):
        seen = {}                 # 프로세스 → 막혔다는 기록 없이 소리 길을 연 채 이어진 횟수(0.2초마다)
        for line in self.proc.stdout:
            now = line.split()
            seen = {p: n for p, n in seen.items() if p in now}
            for pid in now:
                cmd = sh("ps", "-o", "command=", "-p", pid, check=False).stdout.strip()
                if DEVICE not in cmd: continue
                done = set(self.log.read_text().split()) if self.log.exists() else set()
                ours = f"/{DEVICE}/data/Containers/Bundle/" in cmd
                if ours and "unit-failed" not in done and done & {"unit", "queue", "player", "engine", "audioplayer", "speech", "haptic"}: continue
                seen[pid] = seen.get(pid, 0) + 1
                if "unit-failed" in done or seen[pid] > 3:      # 엔진을 준비만 하는 순간은 봐준다
                    os.kill(int(pid), 17)      # 멈춰 소리를 끊고, 무엇이 열었는지 적은 뒤 끈다
                    sh("sample", pid, "1", "-file", "/tmp/store-video-leak.txt", check=False)
                    os.kill(int(pid), 9); self.leaked = f"{cmd.split('/')[-1][:60]} · {sorted(done)}"

    def __exit__(self, *_):
        sh("xcrun", "simctl", "terminate", DEVICE, self.bundle, check=False)
        self.proc.kill()


def build(name):
    path, play = load(name)
    device(*[play["device"]] if "device" in play else [])
    tmp = DD / "build"
    shutil.rmtree(tmp, ignore_errors=True)
    r = sh("xcodebuild", "-project", play["root"] / play["project"], "-scheme", play["scheme"], "-configuration", "Debug",
           "-destination", f"id={DEVICE}", "-derivedDataPath", tmp, "-clonedSourcePackagesDirPath", DD / "packages",
           "-skipMacroValidation", "-skipPackagePluginValidation", "build", check=False)
    if r.returncode: sys.exit("\n".join(list(dict.fromkeys(l for l in r.stdout.splitlines() if "error:" in l))[:8]) or r.stderr[-800:])
    for app in (tmp / "Build/Products/Debug-iphonesimulator").glob("*.app"):
        got = sh("plutil", "-extract", "CFBundleIdentifier", "raw", app / "Info.plist").stdout.strip()
        if got == play["bundle"]:
            APPS.mkdir(exist_ok=True); shutil.rmtree(APPS / f"{path.stem}.app", ignore_errors=True)
            shutil.move(app, APPS / f"{path.stem}.app"); break
    else: sys.exit(f"빌드에 {play['bundle']} 앱이 없다")
    shutil.rmtree(tmp, ignore_errors=True)
    print(f"빌드 {path.stem}")


# ── 녹화 ──────────────────────────────────────────────────────────────
def record(name, dump):
    path, play = load(name)
    device(*[play["device"]] if "device" in play else [])
    run = ["xcodebuild", "-project", HERE / "StoreVideo.xcodeproj", "-scheme", "StoreVideo", "-derivedDataPath", DD,
           "-destination", f"id={DEVICE}"]
    built = list(DD.glob("Build/Products/*.xctestrun"))
    if not built or built[0].stat().st_mtime < (HERE / "Runner/Play.swift").stat().st_mtime:      # 동작을 고쳤으면 다시 빌드한다
        for old in built: old.unlink()
        sh("xcodegen", "generate", "-s", HERE / "project.yml", "-p", HERE)
        r = sh(*run, "build-for-testing", check=False)
        if r.returncode: sys.exit("\n".join(l for l in r.stdout.splitlines() if "error:" in l))
    sh("xcrun", "simctl", "boot", DEVICE, check=False)
    sh("xcrun", "simctl", "bootstatus", DEVICE, "-b")
    sh("xcrun", "simctl", "ui", DEVICE, "appearance", play.get("appearance", "light"))
    sh("xcrun", "simctl", "status_bar", DEVICE, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active",
       "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100")
    app = APPS / f"{path.stem}.app"
    if not app.exists(): sys.exit(f"먼저 빌드한다: store_video.py build {path.stem}")
    if play.get("fresh"): sh("xcrun", "simctl", "uninstall", DEVICE, play["bundle"], check=False)
    sh("xcrun", "simctl", "install", DEVICE, app)
    for p in play.get("grant", []): sh("xcrun", "simctl", "privacy", DEVICE, "grant", p, play["bundle"], check=False)

    if play.get("prepare"):      # 예시 데이터 넣기 등. DEVICE · DATA(앱 데이터 폴더) · APP · PYTHON(pillow 있음) · TOOL(이 폴더) 을 쓸 수 있다
        data = sh("xcrun", "simctl", "get_app_container", DEVICE, play["bundle"], "data").stdout.strip()
        sh("zsh", "-c", play["prepare"], cwd=play["root"], env={**os.environ, "DEVICE": DEVICE, "DATA": data, "APP": str(app),
                                                                         "PYTHON": sys.executable, "SHOT_LANG": play.get("lang", "en"), "TOOL": str(pathlib.Path(__file__).resolve().parent)})
    tmp = scratch()
    lang = play.get("lang", "en")
    if LANG: localize(play, app)
    play["args"] = play.get("args", []) + ["-AppleLanguages", f"({lang})", "-AppleLocale", play.get("locale", "en_US")]
    media = pathlib.Path.home() / f"Library/Developer/CoreSimulator/Devices/{DEVICE}/data/Media/DCIM/100APPLE"
    play["args"] = [x.replace("$MEDIA", str(media)) for x in play["args"]]      # 시뮬레이터에 든 견본 사진
    quiet = Quiet(play["bundle"], tmp)
    play["env"] = {**play.get("env", {}), **quiet.env}
    (tmp / "play.json").write_text(json.dumps({k: v for k, v in play.items() if k not in ("root", "out")}, ensure_ascii=False))
    mov = tmp / "all.mov"
    rec = subprocess.Popen(["xcrun", "simctl", "io", DEVICE, "recordVideo", "--codec", "h264", "--force", str(mov)],
                           stderr=subprocess.DEVNULL)
    try:
        with quiet:
            r = sh(*run, "test-without-building", check=False,
                   env={**os.environ, "TEST_RUNNER_PLAY": str(tmp / "play.json"), "TEST_RUNNER_PLAY_DUMP": "1" if dump else "0"})
    finally:
        rec.send_signal(2); rec.wait()
        # 지워야 실시간 현황(다이내믹 아일랜드의 타이머 등)이 다음 앱 화면에 남지 않는다
        sh("xcrun", "simctl", "uninstall", DEVICE, play["bundle"], check=False)
    if quiet.leaked: sys.exit(f"소리가 스피커로 나가려 해서 껐다(silence.dylib 가 못 막는 소리): {quiet.leaked}")
    print("소리 막음:", " ".join(sorted(set(quiet.log.read_text().split()))) if quiet.log.exists() else "조각이 안 끼워졌다")
    for tree in re.finditer(r"TREE\n(.*?)ENDTREE", r.stdout, re.S) if dump or r.returncode else []:
        print("── 화면")
        seen = re.findall(r"(Button|Cell|Switch|TextField|TextView|SearchField|Slider|Key|SegmentedControl), 0x\w+, \{\{([-\d.]+), ([-\d.]+)\}, \{([\d.]+), ([\d.]+)\}\}(.*)", tree[1])
        print("\n".join(f"{k} ({(float(x) + float(w) / 2) / 440:.2f},{(float(y) + float(h) / 2) / 956:.2f}){rest[:110]}" for k, x, y, w, h, rest in seen))
    if r.returncode:
        sys.exit("\n".join(dict.fromkeys(l for l in r.stdout.splitlines() if "error:" in l)) or r.stdout[-800:])
    out = raw(play); out.parent.mkdir(parents=True, exist_ok=True)
    t0, t1 = pinks(mov)
    start, end, back = (float(t) for t in re.search(r"CUT ([\d.]+) ([\d.]+) ([\d.]+)", r.stdout).groups())
    a, b = t0 + start * min(1, (t1 - t0) / back), min(t0 + end * (t1 - t0) / back, t1) - .1
    first = play["steps"][0]
    if first[0] == "wait" and first[1] >= 1.5: a += .6      # 앱이 열리며 자리 잡는 움직임은 뺀다
    full = tmp / "full.mp4"
    sh("ffmpeg", "-v", "error", "-y", "-i", mov, "-vf", f"fps=30,trim={a}:{b},setpts=PTS-STARTPTS" + (",transpose=2" if play.get("landscape") else ""), "-an",
       "-c:v", "libx264", "-crf", "12", "-preset", "veryfast", "-pix_fmt", "yuv420p", full)
    keep = tighten(full, play.get("length", 16))
    sh("ffmpeg", "-v", "error", "-y", "-i", full, "-vf", f"select='{keep}',setpts=N/30/TB", "-an",
       "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p", out)
    look = play["out"] / "look" / f"{lang}.png"; look.parent.mkdir(exist_ok=True); sheet(out, look)
    print(f"녹화 {b - a:.1f}초 → {duration(out):.1f}초  {out}\n훑어보기 {look}")


def pinks(mov):
    """앞 표시 화면(분홍)이 걷히는 때와 뒤 표시 화면이 들어오기 시작하는 때."""
    w, h, fps = 66, 143, 30
    data = subprocess.run(["ffmpeg", "-v", "error", "-i", str(mov), "-vf", f"fps={fps},scale={w}:{h}", "-f", "rawvideo",
                           "-pix_fmt", "rgb24", "-"], capture_output=True, check=True).stdout
    f = np.frombuffer(data, np.uint8).reshape(-1, h, w, 3).astype(int)
    pink = ((f[..., 0] > 190) & (f[..., 1] < 90) & (f[..., 2] > 190)).mean((1, 2))
    full = np.flatnonzero(pink > .9)
    gap = np.flatnonzero(np.diff(full) > fps)
    if not len(gap):
        shutil.copyfile(mov, "/tmp/store-video-failed.mov")
        sys.exit(f"표시 화면을 못 찾았다 (분홍 {len(full)}장 / {len(f)}장, /tmp/store-video-failed.mov)")
    first, last = full[gap[-1]], full[gap[-1] + 1]
    while pink[last - 1] > .003: last -= 1
    return first / fps, last / fps


def tighten(video, target):
    """멈춘 화면이 긴 곳만 줄여 target 초에 맞춘다(Mac 이 바쁘면 동작 사이가 늘어진다). 움직이는 장면은 그대로 둔다."""
    w, h = 110, 240
    data = subprocess.run(["ffmpeg", "-v", "error", "-i", str(video), "-vf", f"scale={w}:{h}", "-f", "rawvideo",
                           "-pix_fmt", "gray", "-"], capture_output=True, check=True).stdout
    f = np.frombuffer(data, np.uint8).reshape(-1, h, w).astype(int)
    still = np.r_[False, np.abs(np.diff(f, axis=0)).max((1, 2)) < 6]
    runs, n = [], 0
    while n < len(still):
        m = n
        while m < len(still) and still[m]: m += 1
        if m > n: runs.append((n, m))
        n = max(m, n + 1)
    size = lambda cap: len(still) - sum(max(0, b - a - cap) for a, b in runs)
    cap = next((c for c in range(24, 300) if size(c) >= target * 30), 10_000)
    cut = [(a + cap, b - 1) for a, b in runs if b - a > cap]
    return "not(" + ("+".join(f"between(n,{a},{b})" for a, b in cut) or "0") + ")"


def sheet(video, out):
    n = 12; d = duration(video)
    sh("ffmpeg", "-v", "error", "-y", "-i", video, "-vf", f"fps={n / d:.4f},scale=220:-1,tile={n // 2}x2", "-frames:v", "1", out)


def duration(video):
    return float(sh("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", video).stdout)


# ── 검색 결과 그림에서 폰 화면 자리 찾기 ──────────────────────────────────
class Out(type(pathlib.Path())):
    # 앱 스크립트는 그린 파일을 레포 기준 경로로 말한다. 임시 폴더라 레포 밖이어도 멈추지 않게 한다
    def relative_to(self, *a, **k):
        try: return super().relative_to(*a, **k)
        except ValueError: return self


def creative(play):
    path = play["root"] / "scripts" / play.get("creative", {}).get("script", "make_creative_assets.py")
    os.chdir(play["root"])
    sys.path.insert(0, str(path.parent))
    spec = importlib.util.spec_from_file_location("creative", path)
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    return mod


def app_lang(mod, locale):
    """스토어 로케일(en-US) → 앱 스크립트의 언어 키(en)"""
    table = getattr(mod, "STORE", None) or getattr(mod, "LOCALES", None) or {}
    keys = [k for k, v in table.items() if v == locale] if isinstance(table, dict) else []
    known = getattr(mod, "SEARCH", None) or {}
    return next((k for k in [*keys, locale, locale.split("-")[0]] if not known or k in known), locale.split("-")[0])


def fit(play, tmp, locale="en-US"):
    """폰 화면 그림을 검정 · 흰색 · 좌표색으로 바꿔 세 번 그린다. 바탕, 화면 모양(투명도), 자리를 한꺼번에 얻는다."""
    mod = creative(play)
    lang = play.get("creative_lang", {}).get(locale) or app_lang(mod, locale)
    how = play.get("creative", {})      # 스크립트 이름 · 그리는 함수 이름(html) · 그리는 말(draw)이 다른 앱
    body = how.get("html", "search_html")
    original = getattr(mod, body)
    pattern = re.compile(play.get("screen", r'class="phone"[^>]*>\s*(?:<div[^>]*>\s*)*<img[^>]*?src="([^"]+)"'))
    def shot(kind):
        def patched(*a, **k):
            html = original(*a, **k)
            found = list(pattern.finditer(html))
            m = found and found[play.get("phone", 0)]      # 폰이 겹친 그림은 "phone": -1 로 맨 앞(마지막에 그린) 폰을 고른다
            if not m: sys.exit("검색 결과 그림에서 폰을 못 찾았다")
            from urllib.parse import unquote, urlparse
            size = Image.open(unquote(urlparse(m[1]).path)).size if not m[1].startswith("data:") else (1320, 2868)
            w, h = size
            img = np.zeros((h, w, 3), np.uint8)
            if kind == "white": img[:] = 255
            if kind == "uv":
                img[..., 0] = np.linspace(0, 255, w)[None, :]; img[..., 1] = np.linspace(0, 255, h)[:, None]
            f = tmp / f"{kind}-screen.png"; Image.fromarray(img).save(f)
            shot.size = size
            return html[:m.start(1)] + f.as_uri() + html[m.end(1):]
        setattr(mod, body, patched)
        mod.OUT = Out(tmp / kind)
        if how.get("draw"): eval(how["draw"], {"mod": mod, "lang": lang, "out": Out(tmp / kind / "search.png")})
        else: mod.render(lang, "search")
        return np.asarray(Image.open(next(pathlib.Path(tmp / kind).rglob("search.*"))).convert("RGB")).astype(float)
    black, white, uv = shot("black"), shot("white"), shot("uv")
    alpha = (white - black).mean(2) / 255
    solid = alpha > .99
    ys, xs = np.nonzero(solid)
    step = max(1, len(ys) // 200_000)
    ys, xs = ys[::step], xs[::step]
    A = np.stack([xs + .5, ys + .5, np.ones(len(xs))], 1)
    u = np.linalg.lstsq(A, uv[ys, xs, 0] / 255, rcond=None)[0]
    v = np.linalg.lstsq(A, uv[ys, xs, 1] / 255, rcond=None)[0]
    M = np.array([u, v, [0, 0, 1]])
    corner = lambda x, y: (np.linalg.inv(M) @ [x, y, 1])[:2]
    p0, p1, p2 = corner(0, 0), corner(1, 0), corner(0, 1)
    angle = np.degrees(np.arctan2(p1[1] - p0[1], p1[0] - p0[0]))
    Image.fromarray(black.astype(np.uint8)).save(tmp / "bg.png")
    Image.fromarray((alpha.clip(0, 1) * 255).round().astype(np.uint8)).save(tmp / "mask.png")
    return p0, p1, p2, angle, black.shape[1], black.shape[0]


def make(name):
    _, play = load(name)
    video = raw(play)
    other = raw(load(play["search"])[1]) if play.get("search") else video     # 검색 결과 그림이 아이패드인 앱은 그 녹화를 쓴다
    shots = play["out"]
    d = duration(video)
    if not 11 <= d <= 30: sys.exit(f"녹화가 {d:.1f}초다. 15~30초로 맞춘다")
    PW, PH = (1920, 886) if play.get("landscape") else (886, 1920)
    total = max(d, 15.4)          # 애플 하한 15초
    hold = f"tpad=stop_mode=clone:stop_duration={total - d + .1:.2f}"
    done = {}                     # 바탕이 같은 언어는 다시 그리지 않는다
    preview = None
    for loc in play.get("locales", ["en-US"]):
        tmp = scratch()
        pv = shots / "preview" / loc / "app-preview.mp4"; sv = shots / "creative" / loc / "search.mp4"
        pv.parent.mkdir(parents=True, exist_ok=True); sv.parent.mkdir(parents=True, exist_ok=True)
        if preview: shutil.copyfile(preview, pv)
        else:
            sh("ffmpeg", "-v", "error", "-y", "-i", video, *SILENCE, "-vf",
               f"{hold},scale={PW}:{PH}:force_original_aspect_ratio=increase:flags=lanczos,crop={PW}:{PH},setsar=1,format=yuv420p,{BT709}",
               "-map", "0:v", "-map", "1:a", "-t", f"{total:.2f}", *ENCODE, pv)
            preview = pv
        if play.get("search") is False: continue      # 검색 결과 영상을 앱 스크립트가 따로 만드는 앱
        p0, p1, p2, angle, W, H = fit(play, tmp, loc)
        key = (tmp / "bg.png").read_bytes()
        if key in done: shutil.copyfile(done[key], sv); continue
        mask = Image.open(tmp / "mask.png")
        if abs(angle) < .1:       # 폰이 서 있으면 화면 자리만 잘라 붙인다
            x, y, w, h = (int(round(t)) for t in (p0[0], p0[1], p1[0] - p0[0], p2[1] - p0[1]))
            l, t, r, b = max(0, x), max(0, y), min(W, x + w), min(H, y + h)
            place = f"scale={w}:{h}:flags=lanczos,crop={r - l}:{b - t}:{l - x}:{t - y}:exact=1"
            mask.crop((l, t, r, b)).save(tmp / "mask.png")
        else:                     # 기운 폰은 네 귀퉁이가 놓일 자리로 눕힌다
            l = t = 0
            q = ":".join(f"{v:.2f}" for p in (p0, p1, p2, p1 + p2 - p0) for v in p)
            place = f"scale={W}:{H}:flags=lanczos,format=yuv444p,perspective={q}:sense=destination:interpolation=cubic"
        sh("ffmpeg", "-v", "error", "-y", "-loop", "1", "-framerate", "30", "-i", tmp / "bg.png", "-i", other,
           "-loop", "1", "-framerate", "30", "-i", tmp / "mask.png", *SILENCE, "-filter_complex",
           f"[1:v]fps=30,{hold},{place},format=yuv444p[v];[2:v]format=gray[m];[v][m]alphamerge[s];"
           f"[0:v]format=yuv444p[g];[g][s]overlay={l}:{t}:format=yuv444,format=yuv420p,{BT709}[o]",
           "-map", "[o]", "-map", "3:a", "-t", f"{total:.2f}", *ENCODE, sv)
        done[key] = sv
        sh("ffmpeg", "-v", "error", "-y", "-ss", f"{total / 2:.1f}", "-i", sv, "-frames:v", "1", "-vf", "scale=900:-1", tmp / "one.png")
        print(f"{loc} {total:.1f}초 {sv.stat().st_size / 1e6:.0f}MB 한 장 {tmp / 'one.png'}")


def install(name):
    """본 영상을 앱 레포의 docs/screenshots 로 옮긴다. 커밋은 사람이(또는 부른 쪽이) 한다."""
    _, play = load(name)
    for f in play["out"].rglob("*.mp4"):
        if "raw" in f.relative_to(play["out"]).parts: continue      # 녹화 원본은 캐시에만 둔다
        if LANG and f.parent.name != LANG: continue
        if play.get("search") is False and f.name == "search.mp4": continue      # 앱 스크립트가 만든 것을 옛 녹화로 덮지 않는다
        to = play["root"] / "docs/screenshots" / f.relative_to(play["out"])
        to.parent.mkdir(parents=True, exist_ok=True); shutil.copyfile(f, to); print(to)


if __name__ == "__main__":
    if len(sys.argv) < 3: sys.exit(__doc__)
    DD.mkdir(parents=True, exist_ok=True)
    cmd, name = sys.argv[1:3]
    if cmd in ("build", "record"):       # 빌드 · 시뮬레이터는 이 Mac 의 다른 세션과 한 줄로 선다
        HEAVY.parent.mkdir(parents=True, exist_ok=True)
        lock = open(HEAVY, "a"); fcntl.flock(lock, fcntl.LOCK_EX)
    if cmd == "build": build(name)
    elif cmd == "record": record(name, "--dump" in sys.argv)
    elif cmd == "make": make(name)
    elif cmd == "langs":
        path, play = load(name)
        for l in store_locales(play):
            if not l.startswith("en"): print(l, lproj(path.stem, l))
    elif cmd == "install": install(name)
    elif cmd == "fit":
        t = scratch()
        p0, p1, p2, angle, W, H = fit(load(name)[1], t, sys.argv[3] if len(sys.argv) > 3 else "en-US"); print(p0.round(1), p1.round(1), p2.round(1), f"{angle:.2f}°", W, H)
    else: sys.exit(__doc__)
