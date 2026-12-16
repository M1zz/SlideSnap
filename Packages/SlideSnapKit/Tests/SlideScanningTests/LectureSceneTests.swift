import XCTest
import CoreImage
@testable import SlideScanning

/// 합성 강의실 장면에서 장표 모서리를 얼마나 맞게 찾는지.
/// 모서리 하나라도 장면 크기의 `tolerance` 보다 벗어나면 실패로 센다.
final class LectureSceneTests: XCTestCase {

    static let tolerance: CGFloat = 0.03

    struct Outcome { let name: String; let error: CGFloat? }

    static func run(_ detect: (CIImage) -> Quad?) -> [Outcome] {
        LectureScene.all.map { scene in
            let found = detect(scene.render())
            return Outcome(name: scene.name, error: found.map { scene.error(of: $0, truth: scene.expected) })
        }
    }

    static func report(_ title: String, _ outcomes: [Outcome]) -> Int {
        let passed = outcomes.filter { ($0.error ?? 1) < tolerance }.count
        print("── \(title): \(passed)/\(outcomes.count)")
        for o in outcomes {
            let mark = (o.error ?? 1) < tolerance ? "✓" : "✗"
            print("  \(mark) \(o.name): " + (o.error.map { String(format: "%.3f", $0) } ?? "못 찾음"))
        }
        return passed
    }

    /// 실시간 촬영과 같은 길: 512px 로 줄여, 잡음 · 손 떨림이 다른 프레임 12장을 이어서 본다.
    /// 앞 프레임에서 고른 네모를 다음 감지에 넘기고, 정답에 맞은 프레임 수를 센다.
    static func live(_ scene: LectureScene, detect: (CIImage, Quad?) -> Quad?) -> Int {
        var previous: Quad?
        var hits = 0
        for frame in 0..<12 {
            let shake = CGPoint(x: 0.002 * sin(Double(frame)), y: 0.002 * cos(Double(frame) * 1.3))
            let image = scene.render(seed: frame + 1, shake: shake)
            let scale = 512 / image.extent.width
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let found = detect(small, previous)
            previous = found
            var truth = scene.expected
            truth = Quad(topLeft: truth.topLeft + shake, topRight: truth.topRight + shake,
                         bottomRight: truth.bottomRight + shake, bottomLeft: truth.bottomLeft + shake)
            if let found, scene.error(of: found, truth: truth) < tolerance { hits += 1 }
        }
        return hits
    }

    func testLiveFramesFindSlide() {
        var total = 0
        print("── 실시간(512px · 12프레임) 맞은 프레임")
        for scene in LectureScene.all {
            let hits = Self.live(scene) { ScreenDetector.detect(in: $0, previous: $1) }
            total += hits
            print("  \(hits >= 10 ? "✓" : "✗") \(scene.name): \(hits)/12")
        }
        print("── 합계 \(total)/\(LectureScene.all.count * 12)")
        // 변 맞추기 전에는 108/144 — 가린 모서리 · 화면 밖 모서리에서 테두리가 잠기지 않았다. 이어 잡기 뒤 142.
        XCTAssertGreaterThanOrEqual(total, 138)
    }

    func testDetectsSlideInLectureScenes() {
        let passed = Self.report("ScreenDetector", Self.run { ScreenDetector.detect(in: $0) })
        // 변 맞추기 전에는 9/12. '머리 여럿이 아래 3분의 1을 가림' 은 아래 변이 안 보여 한 장으로는 애매하다
        // (실시간에서는 이어 잡기로 맞힌다).
        XCTAssertGreaterThanOrEqual(passed, LectureScene.all.count - 1)
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
}
