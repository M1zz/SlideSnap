#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""앱 미리보기 영상: 녹화 원본에 자막과 끝 화면을 입혀 제출 규격(886x1920, 15~30초)으로 만든다.

사용법: python3 scripts/screenshots/make_preview_video.py <언어> [--out 결과.mp4]
  원본  docs/screenshots/raw/video/<언어>.mov · <언어>.t0   (scripts/screenshots/take_demo_video.sh 가 녹화한다, VIDEO_DIR 로 바꿀 수 있다)
  결과  docs/screenshots/preview/<스토어 로케일>/app-preview.mp4   (DeployBar 가 여기서 읽어 올린다)
        en 은 폴더 없이 docs/screenshots/preview/app-preview.mp4 — 제 영상이 없는 모든 언어가 이것을 쓴다

앱은 `-SSDemoScreen demo` 로 켜지면 정해 둔 시각에 스스로 움직인다(SlideSnap/Debug/DemoMode.swift 의 DemoMode.timeline).
첫 화면이 뜬 순간을 앱이 적어 두고(<언어>.t0), 자막은 그 순간부터 **장면이 바뀌는 시각**에 놓는다.
시연 시각을 바꾸면 아래 SCENES 도 같이 바꾼다.

⚠️ 시뮬레이터가 바쁘면 화면은 앱이 바꾼 시각보다 0.5~1.5초 늦게 바뀐다. 그래서 자막은 예정 시각에 두지 않고,
   예정 시각 뒤에서 화면이 실제로 크게 바뀐 첫 순간을 녹화본에서 찾아 거기에 맞춘다(snap).
⚠️ 녹화는 화면이 바뀔 때만 프레임을 쓴다(가변 프레임). 그런 .mov 는 `-ss` 로 찾아가면 1초쯤 어긋나므로,
   먼저 고정 30fps 중간본으로 풀어 두고 찾기 · 자르기를 모두 그 위에서 한다. 마지막 장면이 멈춰 있으면
   원본이 그 앞에서 끝나므로 중간본에서 마지막 프레임을 늘려 둔다.

자막은 ffmpeg 의 drawtext 로 쓰지 않는다. 태국어처럼 글자를 조합하는 언어가 깨진다.
스크린샷 헤드라인과 같은 길(HTML, 헤드리스 Chrome)로 그려 투명 PNG 로 얹는다.
"""
import os, pathlib, subprocess, sys, tempfile

import numpy as np

LANG = sys.argv[1] if len(sys.argv) > 1 else "ko"
ROOT = pathlib.Path(__file__).resolve().parents[2]
# 스토어 로케일
STORE = {"en": "en-US", "es": "es-ES", "de": "de-DE", "fr": "fr-FR", "nl": "nl-NL"}.get(LANG, LANG)
RAW = pathlib.Path(os.environ.get("VIDEO_DIR", ROOT / "docs" / "screenshots" / "raw" / "video"))
SRC, T0 = RAW / f"{LANG}.mov", RAW / f"{LANG}.t0"
PREVIEW = ROOT / "docs" / "screenshots" / "preview"
OUT = (pathlib.Path(sys.argv[sys.argv.index("--out") + 1]) if "--out" in sys.argv
       else PREVIEW / "app-preview.mp4" if LANG == "en"   # 영어는 모든 언어의 공용 영상
       else PREVIEW / STORE / "app-preview.mp4")
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
W, H = 886, 1920

# 장면이 바뀌는 시각(앱이 뜬 뒤 초). DemoMode.timeline 과 맞춘다:
# 비스듬한 원본 0 (1.8 에 보정본) · 뒤로 장표 그리드 5.0 (8.0 에 발표 목록) · 검색 10.5
SCENES = [0.0, 5.0, 10.5]
LAST_HOLD = 4.5          # 마지막 장면이 실제로 바뀐 뒤 보여 줄 길이
END_CARD = 2.2

# 장면마다 한 줄 + 끝 화면(이름, 부제). 스토어 스크린샷 헤드라인(scripts/screenshots/make_marketing.py)과
# 같은 이야기를 영상 한 줄로. 화면에 실제로 보이는 것만 말한다. 언어마다 따로 쓴다(기계번역 금지).
COPY = {
    "en": ["Shot at an angle? Straightened.",
           "Every lecture, neatly filed",
           "Search the words on your slides",
           ("CatchSlide", "Capture, straighten & search")],
    "ko": ["비스듬히 찍어도 스캔처럼 반듯하게",
           "강의 장표를 발표별로 한눈에",
           "장표 속 글자까지 검색",
           ("장표스냅", "찍으면 반듯하게, 발표별로 정리")],
    "zh-Hans": ["斜着拍，也能像扫描一样摆正",
                "每节课的PPT，按讲座自动归好",
                "PPT里的文字也能搜到",
                ("CatchSlide", "拍摄、矫正、全文搜索")],
    "ja": ["斜め撮りも、まっすぐスキャン",
           "スライドを講義ごとに自動で整理",
           "スライドの文字まで検索できる",
           ("CatchSlide", "撮って整えて、検索まで")],
    "es": ["¿Foto torcida? Se endereza sola",
           "Tus diapositivas, ordenadas por clase",
           "Busca el texto de tus diapositivas",
           ("CatchSlide", "Escáner de diapositivas de clase")],
    "zh-Hant": ["斜著拍，也能自動拉正",
                "每堂課的投影片，依場次歸檔",
                "投影片上的字也能搜尋",
                ("CatchSlide", "拍攝、校正、全文搜尋")],
    "ru": ["Сняли под углом? Выпрямим.",
           "Каждая лекция на своём месте",
           "Поиск по тексту на слайдах",
           ("CatchSlide", "Снимайте, выпрямляйте, ищите")],
    "de": ["Schräg erwischt? Wird begradigt.",
           "Jede Vorlesung sauber abgelegt",
           "Finde jedes Wort auf deinen Folien",
           ("CatchSlide", "Aufnehmen, begradigen, suchen")],
    "fr": ["Photo de travers ? Redressée.",
           "Chaque cours bien rangé",
           "Cherchez dans le texte de vos diapos",
           ("CatchSlide", "Capturez, redressez, cherchez")],
    "it": ["Foto storta? Raddrizzata.",
           "Ogni lezione al suo posto",
           "Cerca le parole nelle diapositive",
           ("CatchSlide", "Raddrizza, archivia, cerca")],
    "pt-BR": ["Foto torta? A gente endireita.",
              "Cada aula no seu lugar",
              "Busque o texto dos seus slides",
              ("CatchSlide", "Endireite, guarde e busque")],
    "th": ["ถ่ายเอียงก็ปรับให้ตรง",
           "สไลด์ทุกคาบ แยกไว้เป็นระเบียบ",
           "ค้นหาได้ถึงตัวอักษรในสไลด์",
           ("CatchSlide", "ภาพตรงเป๊ะ ค้นหาได้ทันที")],
    "vi": ["Chụp nghiêng? Tự nắn thẳng.",
           "Mỗi buổi học một ngăn riêng",
           "Tìm cả chữ trong slide",
           ("CatchSlide", "Chụp, nắn thẳng, tìm kiếm")],
    "cs": ["Foceno šikmo? Narovnáme to.",
           "Každá přednáška úhledně zvlášť",
           "Hledej slova přímo ve slajdech",
           ("CatchSlide", "Foť, narovnej, vyhledávej")],
    "da": ["Taget skævt? Rettet op.",
           "Hver forelæsning pænt sorteret",
           "Søg i teksten på dine slides",
           ("CatchSlide", "Tag billede, ret op, søg")],
    "el": ["Λοξή λήψη; Ισιώνει μόνη της.",
           "Κάθε διάλεξη στη θέση της",
           "Αναζήτηση στις σημειώσεις σας",   # 글자 인식이 그리스어를 못 읽어 메모로 찾는다
           ("CatchSlide", "Λήψη, ίσιωμα και αναζήτηση")],
    "fi": ["Vino kuva? Nyt suorana.",
           "Jokainen luento omassa kansiossaan",
           "Hae sanoja kalvojen tekstistä",
           ("CatchSlide", "Kuvaa, suorista ja hae")],
    "id": ["Difoto miring? Jadi lurus.",
           "Tiap kuliah tersusun rapi",
           "Cari kata di dalam slide",
           ("CatchSlide", "Foto, luruskan, lalu cari")],
    "nb": ["Tatt på skrå? Rettet opp.",
           "Hver forelesning pent sortert",
           "Søk i teksten på lysbildene",
           ("CatchSlide", "Ta bilde, rett opp og søk")],
    "nl": ["Scheve foto? Rechtgezet.",
           "Elk college netjes geordend",
           "Zoek op woorden in je dia's",
           ("CatchSlide", "Rechtzetten, ordenen, zoeken")],
    "pl": ["Krzywe zdjęcie? Już proste.",
           "Każdy wykład na swoim miejscu",
           "Szukaj słów na slajdach",
           ("CatchSlide", "Fotografuj, prostuj, szukaj")],
    "sv": ["Sned bild? Rätas upp.",
           "Varje föreläsning prydligt sorterad",
           "Sök bland orden på dina slides",
           ("CatchSlide", "Fota, räta upp och sök")],
    "tr": ["Eğri mi çektiniz? Düzeltildi.",
           "Her ders kendi yerinde",
           "Slaytlardaki yazılarda arayın",
           ("CatchSlide", "Çekin, düzeltin, metinde arayın")],
}

# 자막 띠: 상태 막대 아래 툴바 자리를 덮는다(가운데는 장표 · 목록이 차지한다)
BAND_TOP, BAND_HEIGHT = 100, 160
BAND_BG, BAND_FG = "#FFFFFF", "#111111"


def to_cfr(dst: pathlib.Path):
    """원본을 제출 크기 · 고정 30fps 로 푼다. 6.9" 녹화(1320x2868)는 위아래 4픽셀씩 덜어 886x1920 비율로."""
    # ⚠️ 시뮬레이터 녹화는 DTS 가 뒤엉켜 있다. 그대로 읽으면 ffmpeg 가 프레임 시각을 몇 초씩 당겨 버린다(+igndts)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-fflags", "+igndts", "-i", str(SRC), "-vf",
                    f"crop=1320:2860:0:4,scale={W}:{H},fps=30,tpad=stop_mode=clone:stop_duration=30",
                    "-an", "-c:v", "libx264", "-preset", "veryfast", "-crf", "12", "-pix_fmt", "yuv420p", str(dst)],
                   check=True)


def gray_frames(cfr: pathlib.Path, a: float, dur: float, fps: int = 20):
    """중간본 a 초부터 dur 초를 작은 흑백 프레임으로."""
    w, h = 110, 238
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{max(a, 0):.3f}", "-t", f"{dur:.3f}", "-i", str(cfr),
                          "-vf", f"fps={fps},scale={w}:{h},format=gray", "-f", "rawvideo", "-"],
                         capture_output=True, check=True).stdout
    n = len(raw) // (w * h)
    return [np.frombuffer(raw[i * w * h:(i + 1) * w * h], np.uint8).astype(float).reshape(h, w) for i in range(n)]


def first_screen(cfr: pathlib.Path, t0: float) -> float:
    """앱의 첫 화면이 보인 시각: 런치 화면(한 가지 색) 뒤 처음으로 내용이 있는 프레임."""
    # 그리기 시작한 한 프레임에 속지 않게, 내용이 있는 프레임이 0.2초 이어진 첫 순간을 고른다
    a = max(t0 - 1.0, 0)
    frames = gray_frames(cfr, a, 6.0)
    for i in range(len(frames) - 4):
        if all(f[40:200].std() > 6 for f in frames[i:i + 4]):
            return a + i / 20
    return t0


def snap(cfr: pathlib.Path, t: float) -> float:
    """예정 시각 t 뒤에서 화면이 크게 바뀌기 시작한 첫 순간. 못 찾으면 t."""
    frames = gray_frames(cfr, t - 0.2, 3.0)
    for i in range(1, len(frames)):
        if np.abs(frames[i] - frames[0]).mean() > 4.0:
            return t - 0.2 + (i - 1) / 20
    return t


def render(html: str, out: pathlib.Path):
    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as f:
        f.write(html)
    # ⚠️ 가끔 아무것도 안 그리고 끝나거나(종료 코드 2) 멈춘다. 1분씩 세 번까지 한다.
    #    새 프로필(--user-data-dir)을 주면 첫 실행 준비에서 멈추므로 주지 않는다.
    for _ in range(3):
        try:
            r = subprocess.run([CHROME, "--headless=new", f"--screenshot={out}", f"--window-size={W},{H}",
                                "--hide-scrollbars", "--default-background-color=00000000",
                                "--force-device-scale-factor=1", f"file://{f.name}"],
                               capture_output=True, timeout=60)
        except subprocess.TimeoutExpired:
            continue
        if r.returncode == 0 and out.exists():
            return
    raise SystemExit("Chrome 이 자막을 그리지 못했다")


BASE_CSS = f"""
html, body {{ margin:0; width:{W}px; height:{H}px; background:transparent; overflow:hidden;
  font-family:-apple-system, "Apple SD Gothic Neo", "Hiragino Sans", "PingFang SC", "Thonburi", sans-serif; }}
:lang(ko) .line {{ word-break:keep-all; }}
"""
# ⚠️ 헤드리스 Chrome 은 -apple-system 을 못 찾아 다음 글꼴(Apple SD Gothic Neo)로 그린다. 거기엔 á · ñ 같은 악센트 글자가
#    없어 그 글자만 다른 글꼴로 튀고, 한자 · 가나도 한국어 모양으로 섞인다. 언어마다 그 언어 글꼴을 앞에 둔다(영어 · 한국어는 그대로).
LEAD_FONT = {"ja": "Hiragino Sans", "zh-Hans": "PingFang SC", "zh-Hant": "PingFang TC", "th": "Thonburi"}.get(
    LANG, None if LANG in ("en", "ko") else "Helvetica Neue")
if LEAD_FONT:
    BASE_CSS += f'html, body {{ font-family:"{LEAD_FONT}", sans-serif; }}\n'


def caption_html(line: str) -> str:
    # 한 줄에 들어가게 글자 크기를 고른다(라틴 문자는 한 글자가 한글의 절반 남짓). 넘치면 두 줄로 고르게 나눈다
    wide = LANG in ("ko", "ja", "zh-Hans", "zh-Hant")
    size = int(max(42, min(54, 780 / (len(line) * (0.98 if wide else 0.54)))))
    return f"""<html lang="{LANG}"><head><meta charset="utf-8"><style>{BASE_CSS}
.band {{ position:absolute; left:0; right:0; top:{BAND_TOP}px; height:{BAND_HEIGHT}px; background:{BAND_BG};
  display:flex; align-items:center; justify-content:center; padding:0 48px; box-shadow:0 8px 24px rgba(0,0,0,0.08); }}
.line {{ color:{BAND_FG}; font-size:{size}px; font-weight:800; letter-spacing:-0.5px; text-align:center; line-height:1.2; text-wrap:balance; }}
</style></head><body><div class="band"><div class="line">{line}</div></div></body></html>"""


def end_html(name: str, line: str) -> str:
    return f"""<html lang="{LANG}"><head><meta charset="utf-8"><style>{BASE_CSS}
body {{ background:rgba(16,18,24,0.93); }}
.box {{ position:absolute; left:0; right:0; top:780px; text-align:center; padding:0 60px; }}
.name {{ color:#fff; font-size:96px; font-weight:800; letter-spacing:-1px; }}
.line {{ color:#b9b2a8; font-size:40px; font-weight:600; margin-top:30px; }}
</style></head><body><div class="box"><div class="name">{name}</div>
<div class="line">{line}</div></div></body></html>"""


def main():
    if LANG not in COPY:
        raise SystemExit(f"모르는 언어: {LANG} (아는 것: {', '.join(COPY)})")
    if not SRC.exists() or not T0.exists():
        raise SystemExit(f"원본이 없다: {SRC} (scripts/screenshots/take_demo_video.sh <UDID> <앱> {LANG})")
    t0 = float(T0.read_text())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        cfr = d / "cfr.mp4"
        to_cfr(cfr)
        # 장면 시각은 첫 화면이 보인 순간부터 센다(앱이 적은 시각과 화면 사이에도 틈이 있다)
        start = first_screen(cfr, t0)
        cuts = [start] + [snap(cfr, start + s) for s in SCENES[1:]]
        clip = cuts[-1] + LAST_HOLD - start
        total = clip + END_CARD
        marks = [c - start for c in cuts]
        spans = list(zip(marks, marks[1:] + [clip]))
        print(f"🎬 [{LANG}] 앱이 뜬 시각 {t0:.2f}s · 첫 화면 {start:.2f}s · 장면 " +
              " / ".join(f"{m:.1f}" for m in marks) + f" · 결과 {total:.1f}s")

        caps = COPY[LANG]
        for i, line in enumerate(caps[:-1]):
            render(caption_html(line), d / f"c{i}.png")
        render(end_html(*caps[-1]), d / "end.png")

        inputs = ["-i", str(cfr)]
        fc = [f"[0:v]trim=start={start:.3f}:duration={clip:.3f},setpts=PTS-STARTPTS,"
              f"tpad=stop_mode=clone:stop_duration={END_CARD}[v0]"]
        last = "v0"
        # 마지막 자막은 끝 화면 밑에 깔려 같이 흐려지게 끝까지 둔다(먼저 사라지면 제목 줄이 한 번 비친다)
        spans[-1] = (spans[-1][0], total)
        overlays = [(d / f"c{i}.png", a, b) for i, (a, b) in enumerate(spans)] + [(d / "end.png", clip, None)]
        for n, (png, a, b) in enumerate(overlays, start=1):
            inputs += ["-loop", "1", "-t", f"{total:.3f}", "-i", str(png)]
            # 자막 띠는 갈아 끼우기만 한다(띠가 흐려졌다 나타나면 그 틈에 제목 줄이 깜빡인다). 끝 화면만 천천히 덮는다
            # 구간은 [a, b) 로 이어 붙인다. trim 으로 자르면 경계에서 한 프레임씩 띠가 빠져 깜빡인다
            if b is not None:
                fc.append(f"[{n}:v]format=rgba[o{n}]")
                fc.append(f"[{last}][o{n}]overlay=0:0:shortest=0:enable='gte(t,{a:.3f})*lt(t,{b:.3f})'[v{n}]")
            else:
                fc.append(f"[{n}:v]format=rgba,fade=t=in:st={a:.3f}:d=0.35:alpha=1[o{n}]")
                fc.append(f"[{last}][o{n}]overlay=0:0:shortest=0[v{n}]")
            last = f"v{n}"
        # ⚠️ App Store Connect 는 색 공간 태그가 sRGB 면 "손상된 파일" 로 돌려보낸다. 소리 트랙이 없어도 그렇다
        fc.append(f"[{last}]format=yuv420p,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709[out]")
        n_audio = len(overlays) + 1
        cmd = (["ffmpeg", "-v", "error", "-y"] + inputs +
               ["-f", "lavfi", "-t", f"{total:.3f}", "-i", "anullsrc=r=44100:cl=stereo",
                "-filter_complex", ";".join(fc), "-map", "[out]", "-map", f"{n_audio}:a",
                "-t", f"{total:.3f}", "-c:v", "libx264", "-profile:v", "high", "-crf", "18",
                "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
                "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", str(OUT)])
        subprocess.run(cmd, check=True)
    print(f"✅ {OUT}")


if __name__ == "__main__":
    main()
