import CoreGraphics

/// 이미지 안에서 슬라이드 영역을 나타내는 사각형.
/// 모든 좌표는 0...1 로 정규화되어 있고, 원점은 왼쪽 위(UIKit 좌표계)입니다.
public struct Quad: Codable, Equatable, Sendable {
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
    ///   - imageSize: 사진 크기(픽셀) — 가로세로 비율만 쓴다. 렌즈 중심은 사진 한가운데로 본다.
    ///   - focal: 초점 거리 — 사진 긴 변을 1로 본 값(`defaultFocal` · `CameraController.focal`).
    /// - Returns: 가로/세로. 계산할 수 없는 모양이면 nil.
    public func trueAspect(imageSize: CGSize, focal: CGFloat) -> CGFloat? {
        unprojected(imageSize: imageSize, focal: focal)?.aspect
    }

    /// 실제 직사각형을 어느 방향에서 찍으면 이렇게 보일 수 있는가.
    ///
    /// 정면에서 본 직사각형은 올려 · 내려 찍으면 이등변 사다리꼴, 옆에서 보면 옆으로 누운 사다리꼴이 된다.
    /// 아무 네모나 그렇게 되지는 않는다 — 네 모서리를 3D 로 되돌렸을 때 가로 변과 세로 변이 직각이어야 한다.
    /// 한쪽 모서리만 끌려간 네모 · 기울어진 평행사변형 · 연 모양은 직각이 되지 않는다. 그런 것은 장표가 아니다.
    /// - Parameter tolerance: 되돌린 모서리가 직각에서 벗어나도 되는 각도(도). 감지 모서리의 흔들림만큼은 봐준다.
    public func isRectangleView(imageSize: CGSize, focal: CGFloat, tolerance: Double = Quad.rectangleTolerance) -> Bool {
        guard isUpright(imageSize: imageSize), let view = unprojected(imageSize: imageSize, focal: focal) else { return false }
        return abs(view.cornerAngle - 90) <= tolerance && Quad.plausibleAspect.contains(view.aspect)
    }

    /// 장표는 서 있다 — 위 · 아래 변은 가로에, 양옆 변은 세로에 가깝다. 45° 돌아간 마름모는 정면의 정사각형일 수는 있어도 장표는 아니다.
    private func isUpright(imageSize: CGSize) -> Bool {
        func lean(_ a: CGPoint, _ b: CGPoint, vertical: Bool) -> Double {
            let dx = Double(b.x - a.x) * Double(imageSize.width), dy = Double(b.y - a.y) * Double(imageSize.height)
            return atan2(abs(vertical ? dx : dy), abs(vertical ? dy : dx)) * 180 / .pi
        }
        return [lean(topLeft, topRight, vertical: false), lean(bottomLeft, bottomRight, vertical: false),
                lean(topLeft, bottomLeft, vertical: true), lean(topRight, bottomRight, vertical: true)]
            .allSatisfy { $0 <= Quad.maxLean }
    }

    /// 변이 가로 · 세로에서 이만큼(도)까지 기울어도 된다 — 폰을 조금 기울여 들고 비스듬히 찍어도 들어온다.
    public static let maxLean: Double = 35

    /// 직각에서 이만큼(도)까지는 감지 흔들림으로 본다. 화면의 1/6 쯤인 장표의 모서리가 512px 감지에서 4px 흔들려도
    /// 99% 가 이 안이다. 그보다 작은 네모는 같은 흔들림에 각도가 더 흔들리므로 `ScreenDetector.isSlideShape` 가 넓혀 준다.
    public static let rectangleTolerance: Double = 6
    /// 실제 비율이 이 안이어야 장표 · 문서다(가늘고 긴 띠 · 막대는 아니다).
    public static let plausibleAspect: ClosedRange<CGFloat> = (1 / 2.6)...2.6

    /// 네 모서리를 카메라 앞의 평면으로 되돌린다 — 실제 가로/세로와, 되돌린 가로 변 · 세로 변 사이의 각도(도).
    private func unprojected(imageSize: CGSize, focal: CGFloat) -> (aspect: CGFloat, cornerAngle: Double)? {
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
        // 모서리까지의 깊이 비율 — 음수면 카메라 뒤로 넘어가는 모양(볼록하지 않은 네모)이다.
        let k2 = dot(cross(m1, m4), m3) / d2
        let k3 = dot(cross(m1, m4), m2) / d3
        guard k2 > 0, k3 > 0 else { return nil }
        // 장표 가로 · 세로 방향(카메라 좌표). 초점 거리로 사진 면의 성분을 펴서 잰다.
        let f = Double(focal)
        func unfold(_ n: SIMD3<Double>) -> SIMD3<Double> { [n.x / f, n.y / f, n.z] }
        let across = unfold(k2 * m2 - m1), down = unfold(k3 * m3 - m1)
        let a = dot(across, across).squareRoot(), b = dot(down, down).squareRoot()
        guard a > 0, b > 0 else { return nil }
        let ratio = a / b
        guard ratio.isFinite, (0.2...5).contains(ratio) else { return nil }
        let angle = acos(max(-1, min(1, dot(across, down) / (a * b)))) * 180 / .pi
        return (CGFloat(ratio), angle)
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
