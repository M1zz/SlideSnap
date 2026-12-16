// swift-tools-version: 6.0
//
// 장표스냅의 아래 층. 위에서 아래로만 기댄다:
//
//   앱(SlideSnap: 화면 · Store · 동기화 · 요금제)
//     └ SlideSnapModels   발표 · 장표 · 녹음 — 저장되는 모양
//         ├ SlideScanning  장표 찾기 · 펴기 · 글자 읽기 · 카메라 (앱을 모른다)
//         └ Transcription  녹음 받아쓰기 · 자막 (앱을 모른다)
//     └ DeckExport        PPTX · Keynote · PDF · ZIP 만들기 (앱을 모른다)
//
// 아래 셋은 장표스냅을 모르므로 다른 앱에 그대로 가져다 쓸 수 있다.
// 기하 · 고르기 규칙은 macOS 에서도 빌드돼 `swift test` 로 시뮬레이터 없이 시험한다.
import PackageDescription

let package = Package(
    name: "SlideSnapKit",
    defaultLocalization: "ko",
    platforms: [.iOS(.v17), .macCatalyst(.v17), .visionOS(.v2), .macOS(.v14)],
    products: [
        .library(name: "SlideSnapModels", targets: ["SlideSnapModels"]),
        .library(name: "SlideScanning", targets: ["SlideScanning"]),
        .library(name: "Transcription", targets: ["Transcription"]),
        .library(name: "DeckExport", targets: ["DeckExport"]),
    ],
    targets: [
        .target(name: "SlideScanning"),
        .target(name: "Transcription"),
        .target(name: "DeckExport", resources: [.copy("Resources/KeynoteTemplate.plist")]),
        .target(name: "SlideSnapModels", dependencies: ["SlideScanning", "Transcription"]),
        .testTarget(name: "SlideScanningTests", dependencies: ["SlideScanning"]),
    ],
    swiftLanguageModes: [.v5]
)
