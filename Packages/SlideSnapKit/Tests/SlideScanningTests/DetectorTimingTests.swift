import XCTest
import CoreImage
@testable import SlideScanning

/// 실시간 감지는 초당 10번 돈다 — 한 번에 걸리는 시간을 장면별로 본다(맥 기준, 폰은 더 느리다).
final class DetectorTimingTests: XCTestCase {
    func testDetectionTimePerFrame() {
        print("── 감지 한 번(512px) 걸린 시간")
        for scene in LectureScene.all {
            let image = scene.render(seed: 3)
            let scale = 512 / image.extent.width
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            _ = ScreenDetector.detect(in: small)
            let start = CFAbsoluteTimeGetCurrent()
            for _ in 0..<5 { _ = ScreenDetector.detect(in: small) }
            print(String(format: "  %@: %.1fms", scene.name, (CFAbsoluteTimeGetCurrent() - start) / 5 * 1000))
        }
    }
}

extension DetectorTimingTests {
    /// 새로 더한 부분만: 회색으로 떠 오기 + 변 맞추기 + 증거 점수, 그리고 비교용 Vision 네모 감지 한 번.
    func testAddedCost() {
        let scene = LectureScene.all[0]
        let image = scene.render(seed: 3)
        let small = image.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        func time(_ body: () -> Void) -> Double {
            body()
            let s = CFAbsoluteTimeGetCurrent(); for _ in 0..<10 { body() }
            return (CFAbsoluteTimeGetCurrent() - s) / 10 * 1000
        }
        let gray = time { _ = GrayImage(small, maxEdge: 512) }
        let g = GrayImage(small, maxEdge: 512)!
        let fit = time { _ = EdgeFit.fit(g, seed: scene.screen) }
        let support = time { _ = EdgeFit.support(g, scene.screen) }
        let vision = time {
            let r = VNDetectRectanglesRequest()
            try? VNImageRequestHandler(ciImage: small, options: [:]).perform([r])
        }
        print(String(format: "── 더한 비용: 회색 %.1fms · 변 맞추기 %.1fms · 증거 %.2fms | 비교: Vision 네모 감지 한 번 %.1fms", gray, fit, support, vision))
    }
}
import Vision
