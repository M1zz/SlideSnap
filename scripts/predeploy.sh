#!/bin/sh
# 배포 전 게이트 — 여기서 실패하면 DeployBar 가 아카이브를 만들지 않는다.
#
# 사용법:
#   sh scripts/predeploy.sh
#
# 다국어(.xcstrings) 검사는 DeployBar 에 내장돼 있으므로 여기서 다시 하지 않는다.
# 이 스크립트는 "이 앱만의" 검사 — 테스트, 금지 패턴 검사 등 — 를 담는다.
#
# ⚠️ CODE_SIGNING_ALLOWED=NO 로 테스트를 빠르게 만들지 말 것.
#    entitlements 가 빠지면 CloudKit 등 실제 배포 경로에서만 터지는 문제를 놓친다.
set -e
ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT"

SCHEME="SlideSnap"
PROJECT_FLAG="-project"
PROJECT="SlideSnap.xcodeproj"

# 시뮬레이터는 **가장 최신 iOS 런타임의 iPhone** 으로 고른다.
# `grep iPhone | head -1` 로 고르면 구버전 런타임 기기가 먼저 잡혀
# "Unable to find a destination matching..." (exit 70) 로 죽는다.
# iPhone Duo 는 뒤로 가기 버튼이 옆에 있어 일반 아이폰 기준의 화면 테스트가 헛짚는다 — 뺀다.
DEST_ID="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
best = None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in devices:
        if d.get("isAvailable") and "iPhone" in d.get("name", "") and "Duo" not in d["name"]:
            if best is None or version > best[0]:
                best = (version, d["udid"])
print(best[1] if best else "")
')"
if [ -z "$DEST_ID" ]; then
  echo "❌ 사용 가능한 iPhone 시뮬레이터가 없습니다"
  xcrun simctl list devices available | head -30
  exit 1
fi
DEST="platform=iOS Simulator,id=$DEST_ID"

# 이 앱은 아직 테스트 타깃이 없다 — 대신 출시 설정(Release)으로 앱·위젯·공유 익스텐션이
# 모두 빌드되는지 본다. DEBUG 전용 데모 모드(DemoMode.swift)가 출시 빌드에서 빠져도
# 컴파일이 깨지지 않는지도 여기서 잡힌다.
echo "🔨 Release 빌드 확인 ($SCHEME)"
xcodebuild build \
  "$PROJECT_FLAG" "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "$DEST" \
  -quiet

echo ""
echo "✅ 게이트 통과 — 배포 가능"
