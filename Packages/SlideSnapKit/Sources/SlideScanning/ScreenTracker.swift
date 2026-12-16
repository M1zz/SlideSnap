import CoreImage
import Vision

/// 사용자가 정해 준 장표 자리를 따라간다 — 네모를 다시 찾지 않고, 화면 전체가 얼마나 밀렸는지만 재서 같이 옮긴다.
///
/// 장표가 어두워 테두리가 안 보이거나, 비슷한 네모가 여럿이어서 감지가 헷갈리는 장면에서도
/// 사람이 한 번 알려 준 자리는 흔들리지 않는다. 움직임은 처음 정한 프레임(기준)에 대어 재므로 조금씩 밀리지 않고,
/// 폰이 크게 옮겨 가면 그 자리에서 기준을 새로 잡는다.
public final class ScreenTracker {
    /// 지금 프레임에서의 장표 자리(정규화, 왼쪽 위 원점).
    public private(set) var quad: Quad

    private var reference: CGImage
    private var referenceQuad: Quad
    private let size: CGSize
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// 기준에서 이만큼 옮겨 가면 기준을 새로 잡는다(겹치는 부분이 줄어 재기 어려워지기 전에).
    static let rebaseDistance: CGFloat = 0.08
    /// 한 번에 이만큼 넘게 옮겨 가면 잘못 잰 것으로 본다.
    static let maxJump: CGFloat = 0.1
    /// 가릴 때 장표 자리를 이만큼 넓힌다(화면 테두리의 번짐 · 빛까지).
    static let maskGrow: CGFloat = 1.06

    /// 장표 자리(조금 넓혀)를 검게 칠한 프레임.
    static func masked(_ frame: CIImage, _ quad: Quad) -> CIImage {
        let e = frame.extent
        let c = CGPoint(x: (quad.topLeft.x + quad.topRight.x + quad.bottomRight.x + quad.bottomLeft.x) / 4,
                        y: (quad.topLeft.y + quad.topRight.y + quad.bottomRight.y + quad.bottomLeft.y) / 4)
        func v(_ p: CGPoint) -> CIVector {
            let g = CGPoint(x: c.x + (p.x - c.x) * maskGrow, y: c.y + (p.y - c.y) * maskGrow)
            return CIVector(x: e.minX + g.x * e.width, y: e.minY + (1 - g.y) * e.height)
        }
        let block = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
            .applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": v(quad.topLeft), "inputTopRight": v(quad.topRight),
                "inputBottomRight": v(quad.bottomRight), "inputBottomLeft": v(quad.bottomLeft)])
        return block.composited(over: frame).cropped(to: e)
    }

    /// - Parameters:
    ///   - frame: 자리를 정한 순간의 프레임(감지용 축소본)
    ///   - quad: 그 프레임에서의 장표 자리
    public init?(frame: CIImage, quad: Quad) {
        guard let image = context.createCGImage(Self.masked(frame, quad), from: frame.extent) else { return nil }
        reference = image
        referenceQuad = quad
        self.quad = quad
        size = frame.extent.size
    }

    /// 정한 때와 같은 모양(방향 · 크기)의 프레임인가. 폰을 돌리면 아니다 — 자리를 다시 정해야 한다.
    public func fits(_ frame: CIImage) -> Bool { frame.extent.size == size }

    /// 새 프레임에서 장표 자리를 옮긴다. 움직임을 못 재면(화면이 가렸거나 많이 흔들림) nil — 그때 `quad` 는 그대로 둔다.
    @discardableResult
    public func track(_ frame: CIImage) -> Quad? {
        guard fits(frame) else { return nil }
        // 평행 이동만 잰다. 원근까지 재는 방식(homography)은 강의 장면에서 몇 %씩 어긋났다 —
        // 손에 든 폰의 움직임은 대부분 밀림이고, 크게 옮겨 가면 기준을 새로 잡으므로 이것이 더 단단하다.
        // 장표 안쪽은 가리고 바깥(벽 · 테두리 · 수납장)으로만 잰다 — 장표가 넘어가면 안쪽이 통째로 바뀌어
        // 그것을 '화면이 크게 밀렸다' 로 잘못 읽는다. 주변은 강의 내내 그대로다.
        let request = VNTranslationalImageRegistrationRequest(targetedCIImage: Self.masked(frame, quad))
        try? VNImageRequestHandler(cgImage: reference, options: [:]).perform([request])
        guard let shift = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform else { return nil }
        // 지금 프레임을 기준에 맞추는 이동(왼쪽 아래 원점 픽셀) → 그 반대로 기준 자리를 지금 프레임에 옮긴다.
        let dx = -shift.tx / size.width, dy = shift.ty / size.height
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        let moved = Quad(topLeft: move(referenceQuad.topLeft), topRight: move(referenceQuad.topRight),
                         bottomRight: move(referenceQuad.bottomRight), bottomLeft: move(referenceQuad.bottomLeft))
        // 감지 한 번 사이(약 0.1초)에 이만큼 뛰는 손 움직임은 없다 — 잘못 잰 것.
        guard plausible(moved), ScreenDetector.maxCornerDelta(moved, quad) < Self.maxJump else { return nil }
        quad = moved
        if ScreenDetector.maxCornerDelta(moved, referenceQuad) > Self.rebaseDistance,
           let image = context.createCGImage(Self.masked(frame, moved), from: frame.extent) {
            reference = image
            referenceQuad = moved
        }
        return moved
    }

    /// 잘못 잰 움직임 거르기: 볼록하고, 크기가 크게 변하지 않고, 화면에서 멀리 벗어나지 않아야 한다.
    private func plausible(_ q: Quad) -> Bool {
        let points = [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft]
        guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && (-0.5...1.5).contains($0.x) && (-0.5...1.5).contains($0.y) }),
              ScreenDetector.isConvex(q) else { return false }
        let ratio = ScreenDetector.area(q) / max(ScreenDetector.area(referenceQuad), 1e-6)
        return (0.6...1.6).contains(ratio)
    }
}
