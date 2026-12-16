import CoreGraphics

/// 이미지 안에서 슬라이드 영역을 나타내는 사각형.
/// 모든 좌표는 0...1 로 정규화되어 있고, 원점은 왼쪽 위(UIKit 좌표계)입니다.
public struct Quad: Codable, Equatable {
    public init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    public var topLeft: CGPoint
    public var topRight: CGPoint
    public var bottomRight: CGPoint
    public var bottomLeft: CGPoint

    /// 이미지 전체 영역
    public static let full = Quad(
        topLeft: CGPoint(x: 0, y: 0),
        topRight: CGPoint(x: 1, y: 0),
        bottomRight: CGPoint(x: 1, y: 1),
        bottomLeft: CGPoint(x: 0, y: 1)
    )

    /// 수동 조정 시작용 기본 사각형 (10% 안쪽)
    public static let defaultInset = Quad(
        topLeft: CGPoint(x: 0.1, y: 0.1),
        topRight: CGPoint(x: 0.9, y: 0.1),
        bottomRight: CGPoint(x: 0.9, y: 0.9),
        bottomLeft: CGPoint(x: 0.1, y: 0.9)
    )

    /// 그림을 시계 방향으로 `degrees`(90 의 배수)만큼 돌렸을 때 같은 자리를 가리키는 사각형.
    public func turned(clockwise degrees: Int) -> Quad {
        var q = self
        for _ in 0..<(((degrees / 90) % 4 + 4) % 4) { q = q.rotatedClockwise() }
        return q
    }

    /// 그림을 시계 방향으로 90° 돌렸을 때 같은 자리를 가리키는 사각형.
    /// 점 (x, y) 는 (1 - y, x) 로 가고, 왼쪽 아래였던 모서리가 왼쪽 위가 된다.
    public func rotatedClockwise() -> Quad {
        func turn(_ p: CGPoint) -> CGPoint { CGPoint(x: 1 - p.y, y: p.x) }
        return Quad(
            topLeft: turn(bottomLeft),
            topRight: turn(topLeft),
            bottomRight: turn(topRight),
            bottomLeft: turn(bottomRight)
        )
    }
}

// MARK: - 실제 비율

extension Quad {
    /// 아이폰 기본(1배) 렌즈의 초점 거리 — 사진 긴 변을 1로 볼 때. 26mm 렌즈의 4:3 사진이 이쯤이다.
    public static let defaultFocal: CGFloat = 0.75

    /// 사진 속 이 네모가 실제로는 가로/세로 얼마인 직사각형인지.
    ///
    /// 장표를 아래에서 올려 찍거나 위에서 내려 찍으면 먼 쪽이 줄어 보인다. 네 변의 길이만 재서 펴면
    /// 세로가 눌린 장표가 된다. 원근은 렌즈의 초점 거리로 정해지므로, 네 모서리와 초점 거리를 알면
    /// 실제 비율을 되찾을 수 있다(Zhang · He, "Whiteboard scanning and image enhancement").
    /// - Parameters:
    ///   - imageSize: 사진 크기(픽셀). 렌즈 중심은 사진 한가운데로 본다.
    ///   - focal: 초점 거리 — 사진 긴 변을 1로 본 값(`defaultFocal` · `CameraController.focal`).
    /// - Returns: 가로/세로. 계산할 수 없는 모양이면 nil.
    public func trueAspect(imageSize: CGSize, focal: CGFloat) -> CGFloat? {
        let long = Double(max(imageSize.width, imageSize.height))
        guard long > 0, focal > 0 else { return nil }
        let w = Double(imageSize.width) / long, h = Double(imageSize.height) / long
        func point(_ p: CGPoint) -> SIMD3<Double> { [(Double(p.x) - 0.5) * w, (Double(p.y) - 0.5) * h, 1] }
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            [a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x]
        }
        func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }

        let m1 = point(topLeft), m2 = point(topRight), m3 = point(bottomLeft), m4 = point(bottomRight)
        let d2 = dot(cross(m2, m4), m3), d3 = dot(cross(m3, m4), m2)
        guard abs(d2) > 1e-12, abs(d3) > 1e-12 else { return nil }
        let k2 = dot(cross(m1, m4), m3) / d2
        let k3 = dot(cross(m1, m4), m2) / d3
        // 장표 가로 · 세로 방향(카메라 좌표). 초점 거리로 사진 면의 성분을 펴서 길이를 잰다.
        let n2 = k2 * m2 - m1, n3 = k3 * m3 - m1
        let f2 = Double(focal * focal)
        let across = (n2.x * n2.x + n2.y * n2.y) / f2 + n2.z * n2.z
        let down = (n3.x * n3.x + n3.y * n3.y) / f2 + n3.z * n3.z
        guard across > 0, down > 0 else { return nil }
        let ratio = (across / down).squareRoot()
        guard ratio.isFinite, (0.2...5).contains(ratio) else { return nil }
        return CGFloat(ratio)
    }

    /// 흔한 화면 비율(16:9 · 16:10 · 4:3)에 아주 가까우면 그 비율로 맞춘다 — 모서리의 작은 흔들림이 비율을 흔들지 않게.
    public static func snappedAspect(_ ratio: CGFloat) -> CGFloat {
        let screens: [CGFloat] = [16.0 / 9, 16.0 / 10, 4.0 / 3]
        for screen in screens {
            for target in [screen, 1 / screen] where abs(ratio / target - 1) < 0.03 { return target }
        }
        return ratio
    }
}
