import XCTest
import CoreGraphics
@testable import SlideScanning

/// 올려 찍고 내려 찍은 장표도 실제 비율로 펴지는지 — 직사각형을 3D 로 기울여 사진에 비춘 뒤 비율을 되찾아 본다.
final class TrueAspectTests: XCTestCase {

    private let size = CGSize(width: 4032, height: 3024)

    /// 가로 `aspect` · 세로 1 인 장표를 `pitch`(위아래 기울기) · `yaw`(좌우) 만큼 돌려 `distance` 앞에 두고,
    /// 사진 한가운데에서 `shift` 만큼 비켜 찍은 네모.
    private func shot(aspect: Double, pitch: Double, yaw: Double = 0, shift: (Double, Double) = (0, 0),
                      distance: Double = 3, focal: Double = 0.75) -> Quad {
        let p = pitch * .pi / 180, y = yaw * .pi / 180
        func project(_ x: Double, _ v: Double) -> CGPoint {
            // 세로축으로 yaw, 가로축으로 pitch 돌린 뒤 앞으로 민다.
            let x1 = x * cos(y), z1 = -x * sin(y)
            let y2 = v * cos(p) - z1 * sin(p), z2 = v * sin(p) + z1 * cos(p)
            let X = x1 + shift.0, Y = y2 + shift.1, Z = z2 + distance
            let w = 1.0, h = size.height / size.width
            return CGPoint(x: focal * X / Z / w + 0.5, y: focal * Y / Z / h + 0.5)
        }
        let a = aspect / 2
        return Quad(topLeft: project(-a, -0.5), topRight: project(a, -0.5),
                    bottomRight: project(a, 0.5), bottomLeft: project(-a, 0.5))
    }

    func shotForTests(aspect: Double, pitch: Double, yaw: Double, shift: (Double, Double)) -> Quad {
        shot(aspect: aspect, pitch: pitch, yaw: yaw, shift: shift)
    }

    /// 네 변 길이로 잰 비율 — 고치기 전의 펴기가 쓰던 것.
    private func naive(_ q: Quad) -> Double {
        func d(_ a: CGPoint, _ b: CGPoint) -> Double { hypot((a.x - b.x) * size.width, (a.y - b.y) * size.height) }
        return (d(q.topLeft, q.topRight) + d(q.bottomLeft, q.bottomRight)) / (d(q.topLeft, q.bottomLeft) + d(q.topRight, q.bottomRight))
    }

    func testRecoversAspectFromBelowAndAbove() throws {
        for pitch in [-40.0, -25, -10, 0, 10, 25, 40] {
            for yaw in [0.0, 20] {
                for shift in [(0.0, 0.0), (0.4, -0.5), (-0.3, 0.6)] {
                    let q = shot(aspect: 16.0 / 9, pitch: pitch, yaw: yaw, shift: shift)
                    let got = try XCTUnwrap(q.trueAspect(imageSize: size, focal: 0.75))
                    XCTAssertEqual(Double(got), 16.0 / 9, accuracy: 0.005, "pitch \(pitch) yaw \(yaw) shift \(shift)")
                }
            }
        }
        // 고치기 전: 40° 올려 찍으면 세로가 눌려 16:9 가 훨씬 납작해졌다.
        XCTAssertGreaterThan(naive(shot(aspect: 16.0 / 9, pitch: 40)), 16.0 / 9 * 1.2)
    }

    func testZoomedLensUsesItsFocal() throws {
        // 2배 확대: 초점 거리가 두 배다.
        let q = shot(aspect: 4.0 / 3, pitch: 30, distance: 6, focal: 1.5)
        XCTAssertEqual(Double(try XCTUnwrap(q.trueAspect(imageSize: size, focal: 1.5))), 4.0 / 3, accuracy: 0.005)
    }

    func testFocalGuessErrorStaysSmall() throws {
        // 초점 거리를 10% 틀려도 30° 올려 찍은 장표가 크게 틀리지 않는다 — 흔한 비율로 맞추면 정확해진다.
        let q = shot(aspect: 16.0 / 9, pitch: 30)
        for focal in [0.68, 0.82] {
            let got = Quad.snappedAspect(try XCTUnwrap(q.trueAspect(imageSize: size, focal: focal)))
            XCTAssertEqual(Double(got), 16.0 / 9, accuracy: 0.06, "focal \(focal)")
        }
    }

    func testSnapsOnlyNearCommonRatios() {
        XCTAssertEqual(Quad.snappedAspect(1.76), 16.0 / 9)
        XCTAssertEqual(Quad.snappedAspect(1.0 / 1.35), 3.0 / 4)
        XCTAssertEqual(Quad.snappedAspect(1.45), 1.45)
    }
}

/// 실제 직사각형을 찍은 모양만 장표로 본다.
final class RectangleViewTests: XCTestCase {
    private let size = CGSize(width: 4032, height: 3024)

    private func quad(_ p: [(Double, Double)]) -> Quad {
        Quad(topLeft: CGPoint(x: p[0].0, y: p[0].1), topRight: CGPoint(x: p[1].0, y: p[1].1),
             bottomRight: CGPoint(x: p[2].0, y: p[2].1), bottomLeft: CGPoint(x: p[3].0, y: p[3].1))
    }

    func testRealSlidesFromAnyAnglePass() {
        let aspect = TrueAspectTests()
        for pitch in [-40.0, -20, 0, 20, 40] {
            for yaw in [-30.0, 0, 30] {
                for shift in [(0.0, 0.0), (0.5, -0.4), (-0.4, 0.5)] {
                    for ratio in [16.0 / 9, 4.0 / 3] {
                        let q = aspect.shotForTests(aspect: ratio, pitch: pitch, yaw: yaw, shift: shift)
                        XCTAssertTrue(q.isRectangleView(imageSize: size, focal: 0.75), "pitch \(pitch) yaw \(yaw) shift \(shift)")
                    }
                }
            }
        }
    }

    func testShapesNoRectangleMakesAreRejected() {
        let weird: [(String, Quad)] = [
            ("한 모서리만 끌려감", quad([(0.2, 0.3), (0.8, 0.3), (0.95, 0.85), (0.2, 0.7)])),
            ("기울어진 평행사변형", quad([(0.3, 0.3), (0.9, 0.3), (0.7, 0.7), (0.1, 0.7)])),
            ("연 모양", quad([(0.5, 0.2), (0.8, 0.5), (0.5, 0.9), (0.2, 0.5)])),
            ("가늘고 긴 띠", quad([(0.1, 0.45), (0.9, 0.45), (0.9, 0.5), (0.1, 0.5)])),
            ("두 변이 반대로 벌어짐", quad([(0.25, 0.25), (0.75, 0.35), (0.8, 0.6), (0.2, 0.75)])),
        ]
        for (name, q) in weird {
            XCTAssertFalse(q.isRectangleView(imageSize: size, focal: 0.75), name)
        }
    }
}
