import XCTest
import CoreGraphics
@testable import SlideScanning

/// 비스듬한 모니터에서 Vision 이 화면 안의 허공에 아래 변을 그어 위쪽 띠만 잡았을 때, 화면 끝까지 채우는지.
final class CutScreenTests: XCTestCase {

    private let aspect: CGFloat = 4.0 / 3

    /// 512×384 회색 그림 — 어두운 바탕에 밝은 네모 하나.
    private func picture(_ q: Quad) -> GrayImage {
        let w = 512, h = 384
        var pixels = [UInt8](repeating: 30, count: w * h)
        for y in 0..<h {
            for x in 0..<w where ScreenDetector.contains(q, CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(w), y: (CGFloat(y) + 0.5) / CGFloat(h))) {
                pixels[y * w + x] = 170
            }
        }
        return GrayImage(width: w, height: h, pixels: pixels)
    }

    private func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    func testFillsScreenBelowLooseEdge() {
        for (pitch, yaw) in [(15.0, 25.0), (-20, -20), (0, 30)] {
            let screen = TrueAspectTests().shotForTests(aspect: 16.0 / 9, pitch: pitch, yaw: yaw, shift: (0, 0))
            let image = picture(screen)
            // 화면 위쪽 60% 띠 — 아래 변은 화면 한가운데의 아무 계단도 없는 곳에 걸려 있다.
            let band = Quad(topLeft: screen.topLeft, topRight: screen.topRight,
                            bottomRight: lerp(screen.topRight, screen.bottomRight, 0.6),
                            bottomLeft: lerp(screen.topLeft, screen.bottomLeft, 0.6))
            let filled = ScreenDetector.completed(band, in: image, aspect: aspect, focal: Quad.defaultFocal)
            XCTAssertLessThan(ScreenDetector.maxCornerDelta(filled, screen), 0.015, "pitch \(pitch) yaw \(yaw)")

            // 위쪽이 잘린 띠도 위로 채운다.
            let lower = Quad(topLeft: lerp(screen.topLeft, screen.bottomLeft, 0.45),
                             topRight: lerp(screen.topRight, screen.bottomRight, 0.45),
                             bottomRight: screen.bottomRight, bottomLeft: screen.bottomLeft)
            let up = ScreenDetector.completed(lower, in: image, aspect: aspect, focal: Quad.defaultFocal)
            XCTAssertLessThan(ScreenDetector.maxCornerDelta(up, screen), 0.015, "위로 pitch \(pitch) yaw \(yaw)")
        }
    }

    func testKeepsFlatBoxWhoseEdgesAreReal() {
        // 네 변이 모두 뚜렷한 납작한 네모(수납장 칸 · 띠 장표)는 그대로 둔다.
        let flat = TrueAspectTests().shotForTests(aspect: 2.4, pitch: 10, yaw: 15, shift: (0, 0))
        let kept = ScreenDetector.completed(flat, in: picture(flat), aspect: aspect, focal: Quad.defaultFocal)
        XCTAssertEqual(kept, flat)
    }

    func testLeavesScreenShapedQuadAlone() {
        let screen = TrueAspectTests().shotForTests(aspect: 16.0 / 9, pitch: 20, yaw: 20, shift: (0, 0))
        let kept = ScreenDetector.completed(screen, in: picture(screen), aspect: aspect, focal: Quad.defaultFocal)
        XCTAssertEqual(kept, screen)
    }
}

/// 수납장 칸 안의 TV — 두 테두리가 모두 글자 영역을 감싸면 안쪽(TV)을 고른다.
final class NestedFrameTests: XCTestCase {
    private let aspect: CGFloat = 4.0 / 3
    private let tv = Quad.q((0.160, 0.337), (0.549, 0.296), (0.549, 0.648), (0.161, 0.660))
    private let cabinet = Quad.q((0.135, 0.338), (0.557, 0.282), (0.560, 0.698), (0.135, 0.701))
    private let text = Quad.q((0.174, 0.359), (0.521, 0.391), (0.521, 0.602), (0.181, 0.617))

    private func inner(_ a: Quad, _ b: Quad, _ document: Quad) -> Quad? {
        ScreenDetector.inner(a, b, around: document, aspect: aspect, focal: Quad.defaultFocal)
    }

    func testPrefersScreenInsideCabinet() {
        XCTAssertEqual(inner(cabinet, tv, text), tv)
        XCTAssertEqual(inner(tv, cabinet, text), tv)
        // 수납장 칸의 모서리 하나가 비뚤게 잡혀도(사진에서 실제로 나온 모양)
        let skewed = Quad.q((0.13, 0.40), (0.56, 0.27), (0.57, 0.70), (0.13, 0.70))
        XCTAssertEqual(inner(tv, skewed, text), tv)
    }

    func testNoOpinionUnlessBothWrapTheText() {
        // 글자 영역을 다 감싸지 못한 안쪽 네모(글자 칸 하나)는 화면이 아니다.
        let card = Quad.q((0.20, 0.40), (0.35, 0.39), (0.35, 0.50), (0.20, 0.51))
        XCTAssertNil(inner(cabinet, card, text))
        // 거의 같은 두 테두리는 고르지 않는다(평소의 이어 잡기에 맡긴다).
        XCTAssertNil(inner(tv, tv, text))
    }
}
