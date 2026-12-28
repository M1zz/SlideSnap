#!/bin/zsh
# 앱 미리보기 영상의 원본을 녹화한다. 손으로 몰지 않는다.
#
#   scripts/screenshots/take_demo_video.sh <아이폰 6.9" 시뮬레이터 UDID> <SlideSnap.app(Debug, iphonesimulator)> <언어...>
#   예) scripts/screenshots/take_demo_video.sh 77F10E07-22CF-4CBC-B6DA-819D3D05387A …/Debug-iphonesimulator/SlideSnap.app en
#
# 준비는 스크린샷과 같다(make_screenshots.sh): 데모 사진을 공유 수신함에 넣고 앱을 열어 실제 보정 파이프라인으로
# 발표를 만든다. 그다음 `-SSDemoScreen demo` 로 켜면 앱이 스스로 한 바퀴 돈다(DemoMode.timeline):
# 비스듬한 원본 → 보정본 → 장표 그리드 → 발표 목록 → 장표 속 글자 검색.
# 원본은 docs/screenshots/raw/video/<언어>.mov(VIDEO_DIR 로 바꿀 수 있다, 커밋하지 않는다),
# 앱이 첫 화면을 띄운 시각(녹화 시작부터 초)은 <언어>.t0. 이어서 make_preview_video.py 가 자막을 입힌다.
set -euo pipefail
cd "${0:A:h}/../.."
D=$1; APP=$2; shift 2
BUNDLE=com.leeo.slidesnap
GROUP=group.com.leeo.slidesnap
OUT="${VIDEO_DIR:-$PWD/docs/screenshots/raw/video}"
WORK=$(mktemp -d)
mkdir -p "$OUT"

locale_for() {
  case $1 in
    ko) echo ko_KR;; en) echo en_US;; en-GB) echo en_GB;; zh-Hans) echo zh_CN;; zh-Hant) echo zh_TW;;
    ja) echo ja_JP;; ru) echo ru_RU;; es) echo es_ES;; de) echo de_DE;; fr) echo fr_FR;; it) echo it_IT;;
    pt-BR) echo pt_BR;; th) echo th_TH;; vi) echo vi_VN;; cs) echo cs_CZ;; da) echo da_DK;; el) echo el_GR;;
    fi) echo fi_FI;; id) echo id_ID;; nb) echo nb_NO;; nl) echo nl_NL;; pl) echo pl_PL;; sv) echo sv_SE;; tr) echo tr_TR;;
    *) echo en_US;;
  esac
}

xcrun simctl ui $D appearance light
xcrun simctl status_bar $D override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 \
  --batteryState charged --batteryLevel 100

for lang in "$@"; do
  echo "── $lang"
  locale=$(locale_for $lang)
  query=$(python3 -c "import sys; sys.path.insert(0, 'scripts/screenshots'); from slides import SEARCH; print(SEARCH['$lang'])")
  # 그리스어는 글자 인식(Vision)이 읽지 못한다. 첫 발표에 데모 메모를 달고 메모 단어로 찾는다(make_screenshots.sh 의 메모 소개와 같다)
  MEMO_ARGS=()
  if [[ $lang == el ]]; then
    query=$(python3 -c "import sys; sys.path.insert(0, 'scripts/screenshots'); from slides import MEMO_SEARCH; print(MEMO_SEARCH['$lang'])")
    MEMO_ARGS=("${(@f)$(python3 -c "
import sys; sys.path.insert(0, 'scripts/screenshots'); from slides import MEMOS
for i, m in MEMOS['$lang'].items(): print(f'-SSDemoMemo{i}'); print(m)")}")
  fi
  python3 scripts/screenshots/make_demo_photos.py $lang "$WORK/demo-$lang"
  # 새로 깐다: 지난 언어의 발표 · 한 번짜리 창(축하 · 할인 · 권유)이 섞이지 않게
  xcrun simctl uninstall $D $BUNDLE 2>/dev/null || true
  xcrun simctl install $D "$APP"
  xcrun simctl privacy $D grant camera $BUNDLE 2>/dev/null || true
  xcrun simctl spawn $D defaults write $BUNDLE leeo.sale.snoozedUntil -date "2099-01-01 00:00:00 +0000"
  xcrun simctl spawn $D defaults write $BUNDLE leeo.celebration.done -array welcome tier.pro
  G=$(xcrun simctl get_app_container $D $BUNDLE $GROUP)
  rm -rf "$G/ShareInbox" "$G/DemoShare"
  cp -R "$WORK/demo-$lang/ShareInbox" "$G/"

  for i in {1..20}; do
    perl -e 'alarm shift; exec @ARGV' 60 xcrun simctl launch $D $BUNDLE -AppleLanguages "($lang)" -AppleLocale $locale -LeeoSaleOff YES >/dev/null && break
    sleep 5
  done
  # 앱이 저장한 장표 수가 넣은 사진 수와 같아질 때까지(발표가 다 만들어질 때까지) 기다린다
  want=$(python3 -c "import json,glob,sys; print(sum(len(json.load(open(m))['files']) for m in glob.glob(sys.argv[1]+'/ShareInbox/*/manifest.json')))" "$WORK/demo-$lang")
  DATA=$(xcrun simctl get_app_container $D $BUNDLE data)
  got=0
  for i in {1..150}; do
    got=$(python3 -c "import json,sys; print(sum(len(p.get('slides',[])) for p in json.load(open(sys.argv[1]))))" "$DATA/Documents/store.json" 2>/dev/null || echo 0)
    [[ $got == $want && -z "$(ls "$G/ShareInbox" 2>/dev/null)" ]] && break
    sleep 2
  done
  [[ $got == $want ]] || { echo "  ❌ 발표를 다 만들지 못함 (${got}/${want})"; exit 1; }
  sleep 6   # 글자 인식 마무리
  xcrun simctl terminate $D $BUNDLE 2>/dev/null || true
  sleep 1

  rm -f "$OUT/$lang.mov" "$OUT/$lang.t0" "$DATA/tmp/demo-t0"
  xcrun simctl io $D recordVideo --codec h264 --force "$OUT/$lang.mov" > "$OUT/$lang.log" 2>&1 &
  R=$!
  # 녹화가 실제로 시작된 시각을 잡는다. 앱이 적는 demo-t0 과 빼서 자막 시각의 출발점으로 쓴다
  REC=$(python3 -c "
import time
while 'Recording started' not in open('$OUT/$lang.log').read(): time.sleep(0.02)
print(time.time())")
  sleep 1.5
  xcrun simctl launch $D $BUNDLE -AppleLanguages "($lang)" -AppleLocale $locale -LeeoSaleOff YES \
    -SSDemoScreen demo -SSDemoSearch "$query" "${MEMO_ARGS[@]}" >/dev/null
  # 앱이 뜨는 데 2~4초, 한 바퀴가 15초쯤이다. 마지막 장면을 조금 더 담는다
  sleep 22
  kill -INT $R
  wait $R 2>/dev/null || true
  rm -f "$OUT/$lang.log"
  [[ -s "$DATA/tmp/demo-t0" ]] || { echo "  ❌ 앱이 시연을 시작하지 않았다(demo-t0 없음)"; exit 1; }
  python3 -c "print(round(float(open('$DATA/tmp/demo-t0').read()) - $REC, 3))" > "$OUT/$lang.t0"
  echo "  녹화 $OUT/$lang.mov (앱이 뜬 시각 $(cat "$OUT/$lang.t0")초)"
done
xcrun simctl terminate $D $BUNDLE 2>/dev/null || true
rm -rf "$WORK"
