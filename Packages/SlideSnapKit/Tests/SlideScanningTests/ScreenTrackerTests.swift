import XCTest
import CoreImage
@testable import SlideScanning

/// 정해 둔 장표 자리가 손 떨림 · 기울어짐 · 장표 넘김에도 붙어 있는지.
/// 실제 실패 장면(SLIDESNAP_PHOTOS)이 있으면 그것으로, 없으면 합성 강의 장면으로 잰다.
final class ScreenTrackerTests: XCTestCase {

    func testFollowsPinnedSlideThroughShakeAndSlideChange() throws {
        var scenes: [(String, CIImage, Quad)] = LectureScene.all.prefix(4).map { ($0.name, $0.render(), $0.expected) }
        if let dir = ProcessInfo.processInfo.environment["SLIDESNAP_PHOTOS"] {
            for (file, truth) in [("IMG_0637.JPG", Quad.q((0.160, 0.337), (0.549, 0.296), (0.549, 0.648), (0.161, 0.660))),
                                  ("IMG_0651.JPG", Quad.q((0.229, 0.289), (0.621, 0.314), (0.627, 0.628), (0.249, 0.723)))] {
                let full = CIImage(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(file), options: [.applyOrientationProperty: true])!
                scenes.append((file, full, truth))
            }
        }
        for (name, full, truth) in scenes {
            let scale = 512 / max(full.extent.width, full.extent.height)
            let base = full.transformed(by: CGAffineTransform(translationX: -full.extent.minX, y: -full.extent.minY))
            let W = base.extent.width, H = base.extent.height
            let changed = Self.pasteSlide(into: base, at: truth)

            var tracker: ScreenTracker?
            var worst: CGFloat = 0, misses = 0
            for frame in 0..<40 {
                // 천천히 밀리며(최대 약 6%) 살짝 돌고, 프레임마다 손이 떨린다.
                let t = CGFloat(frame) / 39
                let motion = CGAffineTransform(translationX: W / 2, y: H / 2)
                    .rotated(by: 0.035 * sin(t * 3))
                    .translatedBy(x: -W / 2, y: -H / 2)
                    .concatenating(CGAffineTransform(translationX: W * (0.06 * t + 0.004 * sin(CGFloat(frame) * 2.1)),
                                                     y: H * (-0.04 * t + 0.004 * cos(CGFloat(frame) * 1.3))))
                let source = frame >= 20 ? changed : base     // 20번째부터 다음 장표
                let shot = source.transformed(by: motion).cropped(to: base.extent)
                    .composited(over: CIImage(color: .black).cropped(to: base.extent))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let expected = Self.move(truth, motion, W, H)
                if let tracker {
                    if tracker.track(shot) == nil { misses += 1 }
                    worst = max(worst, ScreenDetector.maxCornerDelta(tracker.quad, expected))
                } else {
                    tracker = ScreenTracker(frame: shot, quad: expected)
                }
            }
            print(String(format: "── 따라가기 %@: 가장 크게 어긋남 %.3f · 못 잰 프레임 %d/39", name, worst, misses))
            // 남는 어긋남은 대부분 돌아감(최대 2°)에서 온다 — 밀림만 재므로.
            XCTAssertLessThan(worst, 0.04, name)
            XCTAssertLessThanOrEqual(misses, 3, name)
        }
    }

    /// 정규화(왼쪽 위 원점) 네모를 CI 변환(왼쪽 아래 원점 픽셀)으로 옮긴다.
    static func move(_ q: Quad, _ m: CGAffineTransform, _ W: CGFloat, _ H: CGFloat) -> Quad {
        func f(_ p: CGPoint) -> CGPoint {
            let r = CGPoint(x: p.x * W, y: (1 - p.y) * H).applying(m)
            return CGPoint(x: r.x / W, y: 1 - r.y / H)
        }
        return Quad(topLeft: f(q.topLeft), topRight: f(q.topRight), bottomRight: f(q.bottomRight), bottomLeft: f(q.bottomLeft))
    }

    /// 장표 자리에 다른 장표(밝은 바탕 + 줄무늬 글자 흉내)를 원근에 맞춰 붙인다 — 다음 장표로 넘어간 화면.
    static func pasteSlide(into image: CIImage, at q: Quad) -> CIImage {
        let W = image.extent.width, H = image.extent.height
        let slide = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 0.95, green: 0.95, blue: 0.9), "inputColor1": CIColor(red: 0.2, green: 0.3, blue: 0.5),
            "inputWidth": 9, "inputSharpness": 1])!.outputImage!
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            .cropped(to: CGRect(x: 0, y: 0, width: 800, height: 450))
        func v(_ p: CGPoint) -> CIVector { CIVector(x: p.x * W, y: (1 - p.y) * H) }
        let warped = slide.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": v(q.topLeft), "inputTopRight": v(q.topRight),
            "inputBottomRight": v(q.bottomRight), "inputBottomLeft": v(q.bottomLeft)])
        return warped.composited(over: image).cropped(to: image.extent)
    }
}
