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
