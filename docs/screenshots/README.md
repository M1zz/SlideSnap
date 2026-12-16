# 스토어 그림

스크린샷은 `scripts/screenshots/make_screenshots.sh` 가 찍고 `scripts/screenshots/make_marketing.py` 가 합성한다.

## 앱 미리보기 영상

손으로 조작하지 않는다. 앱이 `-SSDemoScreen demo` 로 켜지면 정해진 시각에 스스로 한 바퀴 돈다
(`SlideSnap/Debug/DemoMode.swift` 의 `DemoMode.timeline`, DEBUG 전용). 그래서 언어마다 같은 동작이 찍힌다.

| 앱 시각 | 장면 | 자막(en) |
| --- | --- | --- |
| 0 | 첫 발표 둘째 장표를 '원본'(비스듬히 찍은 사진)으로, 1.8초에 '보정본' | Shot at an angle? Straightened. |
| 5.0 | 뒤로: 장표 그리드, 8.0초에 발표 목록 | Every lecture, neatly filed |
| 10.5 | 검색칸에 한 글자씩(`slides.py` 의 `SEARCH`) → 장표 속 글자로 찾은 결과 | Search the words on your slides |

```sh
# 1) Debug 빌드를 6.9" 아이폰 시뮬레이터용으로 만들고, 그 시뮬레이터를 켜 둔다
# 2) 녹화: 스크린샷과 같은 데모 사진으로 발표를 만든 뒤 찍는다 (원본은 docs/screenshots/raw/video/, 커밋하지 않는다)
scripts/screenshots/take_demo_video.sh <UDID> <SlideSnap.app> en
# 3) 자막 · 끝 화면 (886x1920 · 무음 AAC · bt709) → docs/screenshots/preview/<로케일>/app-preview.mp4
python3 scripts/screenshots/make_preview_video.py en
```

- 시연 시각을 바꾸면 `make_preview_video.py` 의 `SCENES` 도 같이 바꾼다. 자막은 예정 시각 뒤 화면이 실제로 바뀐 순간에 맞춘다.
- 언어를 더하려면 `make_preview_video.py` 의 `COPY` 에 그 언어 줄(자막 셋 + 끝 화면)을 더한다. 기계번역하지 않는다.
  장표 · 검색어는 스크린샷과 같은 `slides.py` · `locales/<언어>.json` 을 쓴다. 그리스어는 글자 인식이 읽지 못해 검색 장면이 빈다.
