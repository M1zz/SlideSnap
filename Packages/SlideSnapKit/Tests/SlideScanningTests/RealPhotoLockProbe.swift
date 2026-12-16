import XCTest
import CoreImage
@testable import SlideScanning

/// 실제 사진을 실시간처럼 — 프레임마다 잡음 · 손 떨림을 주고 512px 로 — 감지해, 테두리가 잠기는지 본다.
/// CameraController 와 같은 규칙: 직전과 모서리 차이가 0.045 안이면 안정 +1, 5번 연속이면 잠김.
/// 사진(사용자가 보내 준 실패 장면 — 사무실 화면이 찍혀 있어 레포에 넣지 않는다)은 SLIDESNAP_PHOTOS 폴더로 줄 때만 돈다.
/// 이어 잡기 전에는 두 장면 모두 30프레임 내내 잠기지 않았다(그래서 찍히지 않았다).
final class RealPhotoLockProbe: XCTestCase {
    func testLock() throws { try run("지금") { ScreenDetector.detect(in: $0, previous: $1) } }

    func run(_ label: String, _ detect: (CIImage, Quad?) -> Quad?) throws {
        guard let dir = ProcessInfo.processInfo.environment["SLIDESNAP_PHOTOS"] else { throw XCTSkip("사진 폴더 없음") }
        for file in ["IMG_0637.JPG", "IMG_0651.JPG"] {
            let full = CIImage(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(file), options: [.applyOrientationProperty: true])!
            let scale = 512 / max(full.extent.width, full.extent.height)
            var previous: Quad?, smoothed: Quad?, stable = 0, lockedAt: Int?
            var line = ""
            for frame in 0..<30 {
                let shift = CGAffineTransform(translationX: CGFloat(3 * sin(Double(frame))), y: CGFloat(3 * cos(Double(frame) * 1.7)))
                let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
                    .transformed(by: CGAffineTransform(translationX: CGFloat(frame * 37), y: CGFloat(frame * 53)))
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 0.04, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.04, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0.04, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                        "inputBiasVector": CIVector(x: -0.02, y: -0.02, z: -0.02, w: 0)])
                let moved = full.transformed(by: shift).cropped(to: full.extent)
                let noisy = grain.cropped(to: moved.extent).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: moved]).cropped(to: moved.extent)
                let small = noisy.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let q = detect(small, smoothed)
                if let q, let prev = smoothed {
                    stable = ScreenDetector.maxCornerDelta(prev, q) < (stable >= 5 ? 0.08 : 0.045) ? stable + 1 : 0
                    smoothed = Quad(topLeft: mix(prev.topLeft, q.topLeft), topRight: mix(prev.topRight, q.topRight),
                                    bottomRight: mix(prev.bottomRight, q.bottomRight), bottomLeft: mix(prev.bottomLeft, q.bottomLeft))
                } else { smoothed = q; stable = 0 }
                if stable >= 5, lockedAt == nil { lockedAt = frame }
                if false, let q { print(String(format: "  f%d (%.2f,%.2f)(%.2f,%.2f)(%.2f,%.2f)(%.2f,%.2f) 직전과 %.3f", frame, q.topLeft.x, q.topLeft.y, q.topRight.x, q.topRight.y, q.bottomRight.x, q.bottomRight.y, q.bottomLeft.x, q.bottomLeft.y, previous.map { ScreenDetector.maxCornerDelta($0, q) } ?? 0)) }
                line += q == nil ? "·" : (stable >= 5 ? "L" : "o")
                previous = q
            }
            _ = previous
            let truth: [String: Quad] = [
                "IMG_0637.JPG": .q((0.160, 0.337), (0.549, 0.296), (0.549, 0.648), (0.161, 0.660)),
                "IMG_0651.JPG": .q((0.229, 0.289), (0.621, 0.314), (0.627, 0.628), (0.249, 0.723)),
            ]
            if let q = smoothed { print(String(format: "   마지막 (%.2f,%.2f)(%.2f,%.2f)(%.2f,%.2f)(%.2f,%.2f) 정답과 %.3f", q.topLeft.x, q.topLeft.y, q.topRight.x, q.topRight.y, q.bottomRight.x, q.bottomRight.y, q.bottomLeft.x, q.bottomLeft.y, ScreenDetector.maxCornerDelta(q, truth[file]!))) }
            XCTAssertNotNil(lockedAt.flatMap { $0 <= 10 ? $0 : nil }, "\(file) 이 10프레임 안에 잠기지 않는다")
            XCTAssertEqual(line.suffix(10), "LLLLLLLLLL", "\(file) 잠긴 뒤 풀린다")
            print("LOCK \(label) \(file): \(line)  잠김 \(lockedAt.map { "\($0)번째 프레임" } ?? "안 됨")")
        }
    }
    private func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * 0.45, y: a.y + (b.y - a.y) * 0.45) }
}
