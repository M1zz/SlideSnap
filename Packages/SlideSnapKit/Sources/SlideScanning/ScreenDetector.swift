import Foundation
import Vision
import CoreImage

/// 사진 속에서 '장표 화면'을 고른다. 실시간 감지(CameraController)와 찍은 사진의 자르기(ImageProcessor)가 같은 규칙을 쓴다.
///
/// 네모 감지(VNDetectRectanglesRequest)만으로 '가장 큰 네모'를 고르면 강의실에서 자주 틀린다.
/// TV 를 둘러싼 수납장 · 벽 칸이 화면보다 크고, 크기가 비슷한 테두리 두 개가 번갈아 1등이 되어
/// 테두리가 잠기지 않으니(자동 촬영이 안 된다), 잠기더라도 가구를 찍는다. 그래서
/// 1) 그림자를 밝힌 사본 · 색을 키운 사본에서도 네모를 찾는다 — 어두운 장표를 띄운 검은 TV 는 원본에서 테두리가 안 잡히고,
///    어두운 수납장에 들어앉은 TV 는 밝기로는 수납장과 구분되지 않는다(색으로만 갈린다).
/// 2) 장표처럼 가로로 긴 네모만 후보로 둔다(수납장은 거의 정사각형이다).
/// 3) 문서 감지(VNDetectDocumentSegmentationRequest)가 가리키는 곳을 감싸는 가장 작은 후보를 고른다.
/// 4) 직전에 고른 네모가 아직 후보에 있으면 그것을 이어 간다(테두리가 이리저리 뛰지 않게).
/// 어느 단계든 실제 직사각형을 찍어서는 나올 수 없는 모양(→ `Quad.isRectangleView`)은 장표로 보지 않는다.
public enum ScreenDetector {

    /// 이미지에서 장표 화면을 찾는다. 결과는 왼쪽 위 원점, 0...1 정규화 좌표.
    /// - Parameters:
    ///   - image: 바로 선(.up) 이미지. 긴 변 500~1000px 정도로 줄여서 넘긴다.
    ///   - previous: 직전에 고른 모서리(같은 좌표계). 있으면 그 자리를 이어 간다.
    ///   - anchor: 사용자가 '이 장표' 라고 누른 점(정규화). 있으면 그 점을 담은 화면만 고른다.
    ///   - focal: 렌즈의 초점 거리(사진 긴 변 = 1, 확대 포함) — 장표가 될 수 있는 모양인지 가릴 때 쓴다.
    public static func detect(in image: CIImage, previous: Quad? = nil, anchor: CGPoint? = nil,
                              focal: CGFloat = Quad.defaultFocal) -> Quad? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let aspect = extent.width / extent.height

        // 원점이 (0,0)이 아니면 Vision 이 엉뚱한 곳을 본다.
        let source = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        // 그림자를 밝힌 사본: 어두운 화면과 검은 테두리 사이의 경계가 살아난다.
        let brightened = source.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.5])
        // 색을 키운 사본: 수납장 · 벽에 들어앉은 TV 는 테두리가 주변과 밝기는 같고 색(검푸름 · 나무색)만 다르다.
        let saturated = source.applyingFilter("CIColorControls", parameters: ["inputSaturation": 4])

        var rects: [Quad] = []
        rects += rectangles(in: source)
        rects += rectangles(in: brightened)
        rects += rectangles(in: saturated)

        let documentRequest = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(ciImage: source, options: [:]).perform([documentRequest])
        let document = documentRequest.results?
            .filter { $0.confidence >= 0.5 }
            .max { $0.confidence < $1.confidence }
            .map(quad(from:))
            .flatMap { isSlideShape($0, aspect: aspect, focal: focal) ? $0 : nil }
        let previous = previous.flatMap { isSlideShape($0, aspect: aspect, focal: focal) ? $0 : nil }

        let picked = pick(rects: rects, document: document, aspect: aspect, previous: previous, anchor: anchor, focal: focal)
        guard let gray = GrayImage(source, maxEdge: 512) else { return picked }

        var chosen: Quad?
        if let picked {
            // Vision 의 모서리를 장표 바탕이 끝나는 계단에 맞춰 다듬는다 — 가깝고, 테두리 증거가 늘 때만.
            if let refined = EdgeFit.fit(gray, seed: picked), maxCornerDelta(refined, picked) < refineLimit,
               isSlideShape(refined, aspect: aspect, focal: focal),
               EdgeFit.support(gray, refined) >= EdgeFit.support(gray, picked) {
                chosen = refined
            } else {
                chosen = picked
            }
        } else {
            // Vision 이 못 찾았다(모서리가 가림 · 화면 밖). 장표가 있을 법한 자리에서 네 변을 맞춘 것 가운데 증거가 가장 많은 것.
            chosen = seeds(previous: previous, document: document, anchor: anchor, source: source)
                .compactMap { seed -> Quad? in
                    guard let fitted = EdgeFit.fit(gray, seed: seed.quad, outwardOnly: seed.inside),
                          screenRatio.contains(ratio(of: fitted, aspect: aspect)),
                          isSlideShape(fitted, aspect: aspect, focal: focal),
                          anchor.map({ contains(fitted, $0) }) ?? true else { return nil }
                    return fitted
                }
                .max { EdgeFit.support(gray, $0) < EdgeFit.support(gray, $1) }
        }
        chosen = chosen.map { completed($0, in: gray, aspect: aspect, focal: focal) }

        // 이어 잡기: 직전 테두리가 이번에도 테두리 위에 놓여 있으면 바꾸지 않는다.
        // 프레임마다 1등을 새로 뽑으면 비슷한 후보(선반까지 · 수납장 바닥까지) 사이를 오가며 잠기지 않는다 — 그러면 찍히지 않는다.
        if let previous, anchor.map({ contains(previous, $0) }) ?? true {
            // 둘이 글자 영역을 함께 감싼 겹친 테두리(수납장 칸 안의 TV)면 테두리의 뚜렷함과 상관없이 안쪽 것.
            if let chosen, let document, let inner = inner(previous, chosen, around: document, aspect: aspect, focal: focal) {
                return inner
            }
            let kept = EdgeFit.support(gray, previous)
            if let chosen {
                if kept >= keepShare * EdgeFit.support(gray, chosen) { return previous }
            } else if kept >= minKeepSupport {
                return previous
            }
        }
        return chosen
    }

    /// 화면은 글자를 감싼 가장 안쪽 테두리다 — 수납장 칸 · 벽 칸 · 모니터 베젤은 그 바깥에 있다.
    /// 두 네모가 모두 글자 영역을 감싸고 하나가 다른 하나 안에 들면 안쪽 것, 아니면 nil.
    /// (수납장 칸은 TV 테두리보다 뚜렷하기 쉬워 테두리 증거로는 TV 를 고를 수 없다.)
    /// 화면보다 납작한 안쪽 것(화면 위쪽 띠 — `completed` 가 채운 것의 원래 모양)은 고르지 않는다.
    static func inner(_ a: Quad, _ b: Quad, around document: Quad, aspect: CGFloat, focal: CGFloat) -> Quad? {
        guard coverage(of: document, by: a) >= containThreshold, coverage(of: document, by: b) >= containThreshold else { return nil }
        // 한쪽만 다른 쪽 안에 들어야 한다 — 거의 같은 두 테두리는 서로 감싸니 평소의 이어 잡기에 맡긴다.
        let bInA = coverage(of: b, by: a) >= nestThreshold, aInB = coverage(of: a, by: b) >= nestThreshold
        guard bInA != aInB else { return nil }
        let inside = bInA ? b : a
        guard let ratio = inside.trueAspect(imageSize: CGSize(width: aspect, height: 1), focal: focal),
              ratio <= widestScreen else { return nil }
        return inside
    }

    /// 이만큼 이상 안에 들면 겹친 테두리로 본다 — 바깥 테두리의 모서리 하나가 몇 픽셀 비뚤게 잡혀도.
    static let nestThreshold: CGFloat = 0.9

    /// 직전 테두리의 증거가 이번에 고른 것의 이만큼 이상이면 직전 것을 그대로 둔다.
    static let keepShare: Double = 0.85
    /// 이번에 아무것도 못 찾았을 때 직전 테두리를 이어 가려면 필요한 증거(변 위 안팎 밝기 차이, 0~255).
    static let minKeepSupport: Double = 30

    /// 다듬은 모서리가 Vision 의 것과 이만큼 안이면 같은 것을 가리킨다고 본다.
    static let refineLimit: CGFloat = 0.05

    // MARK: - 잘린 화면 채우기

    /// 화면은 16:9 보다 납작하지 않다. 이보다 납작한 네모는 화면 안의 창 · 칸 경계에 변 하나가 걸린 것이다.
    static let widestScreen: CGFloat = 1.9
    /// 채운 네모의 실제 가로/세로가 이 안이어야 한다(4:3 ~ 16:9, 초점 거리 어림만큼 넓게).
    static let screenAspects: ClosedRange<CGFloat> = 1.25...1.85
    /// 변 위 안팎 밝기 차이(0~255)가 이보다 작으면 그 변은 테두리가 아니라 허공에 걸린 것이다.
    static let looseSide: Double = 12

    /// 비스듬한 모니터를 찍으면 Vision 이 화면 안의 창 경계를 아래(위) 변으로 잡아 화면 위쪽 띠만 담곤 한다.
    /// 그런 띠는 실제 비율이 화면보다 훨씬 납작하고, 그 변은 밝기 계단 위에 놓여 있지 않다.
    /// (수납장 칸처럼 정말 납작한 테두리는 변마다 계단이 뚜렷하다 — 건드리지 않는다.)
    /// 그런 변만 양옆 변을 따라 밀어 보며
    /// 화면 비율이 되는 자리 가운데 밝기 계단이 가장 뚜렷한 곳을 진짜 변으로 삼는다.
    /// 민 변은 원래 위 · 아래 변이 만나는 소실점을 지나게 둔다 — 실제 장표에서 위 · 아래 변은 평행이다.
    static func completed(_ q: Quad, in gray: GrayImage, aspect: CGFloat, focal: CGFloat) -> Quad {
        guard let ratio = q.trueAspect(imageSize: CGSize(width: aspect, height: 1), focal: focal),
              ratio > widestScreen else { return q }
        let found = [true, false].compactMap { extended(q, downward: $0, in: gray, aspect: aspect, focal: focal) }
        return found.max { $0.support < $1.support }?.quad ?? q
    }

    private static func extended(_ q: Quad, downward: Bool, in gray: GrayImage, aspect: CGFloat,
                                 focal: CGFloat) -> (quad: Quad, support: Double)? {
        // 고정 변(fa→fb)과 미는 변(ma→mb). 미는 변의 새 자리는 옆변 fa→ma, fb→mb 의 연장선 위에 있다.
        let (fa, fb, ma, mb) = downward ? (q.topLeft, q.topRight, q.bottomLeft, q.bottomRight)
                                        : (q.bottomLeft, q.bottomRight, q.topLeft, q.topRight)
        guard let fixed = Line(through: fa, fb), let moving = Line(through: ma, mb),
              let farSide = Line(through: fb, mb) else { return nil }
        let vanishing = fixed.intersection(moving)
        let center = CGPoint(x: (fa.x + fb.x + ma.x + mb.x) / 4, y: (fa.y + fb.y + ma.y + mb.y) / 4)
        guard let current = EdgeFit.sideSupport(gray, from: ma, to: mb, inside: center), current < looseSide else { return nil }
        let size = CGSize(width: aspect, height: 1)

        var best: (quad: Quad, support: Double)?
        for i in 1...120 {
            let t = 1 + CGFloat(i) * 0.01
            let a = CGPoint(x: fa.x + (ma.x - fa.x) * t, y: fa.y + (ma.y - fa.y) * t)
            let edge = vanishing.flatMap { Line(through: a, $0) }
                ?? Line(a: moving.a, b: moving.b, c: moving.a * a.x + moving.b * a.y)
            guard let b = edge.intersection(farSide) else { continue }
            let quad = downward ? Quad(topLeft: fa, topRight: fb, bottomRight: b, bottomLeft: a)
                                : Quad(topLeft: a, topRight: b, bottomRight: fb, bottomLeft: fa)
            guard let ratio = quad.trueAspect(imageSize: size, focal: focal) else { continue }
            if ratio < screenAspects.lowerBound { break }
            guard screenAspects.contains(ratio), isSlideShape(quad, aspect: aspect, focal: focal),
                  let support = EdgeFit.sideSupport(gray, from: a, to: b, inside: center) else { continue }
            if support > best?.support ?? 0 { best = (quad, support) }
        }
        // 뚜렷한 계단이 있어야 믿는다 — 없으면 정말 납작한 장표일 수도 있다.
        guard let best, best.support >= minKeepSupport else { return nil }
        return best
    }

    /// 변을 맞춰 볼 출발 자리. 앞의 것일수록 믿을 만하다.
    /// - 직전 프레임의 네모: 잠깐 가려도 같은 장표를 이어 잡는다.
    /// - 문서 감지 영역: 화면 밖 모서리 쪽은 화면 가장자리에 붙어 나온다.
    /// - 누른 점 · 글자 묶음: 장표 안쪽이라 바깥으로 넓혀 가며 찾는다.
    private static func seeds(previous: Quad?, document: Quad?, anchor: CGPoint?, source: CIImage) -> [(quad: Quad, inside: Bool)] {
        var seeds: [(quad: Quad, inside: Bool)] = []
        if let previous { seeds.append((previous, false)) }
        if let document { seeds.append((document, false)) }
        if let anchor { seeds.append((box(around: anchor, radius: 0.03), true)) }
        if let text = textCluster(in: source) { seeds.append((text, true)) }
        return seeds
    }

    private static func box(around p: CGPoint, radius r: CGFloat) -> Quad {
        Quad(topLeft: CGPoint(x: p.x - r, y: p.y - r), topRight: CGPoint(x: p.x + r, y: p.y - r),
             bottomRight: CGPoint(x: p.x + r, y: p.y + r), bottomLeft: CGPoint(x: p.x - r, y: p.y + r))
    }

    /// 장표만 한 글자 묶음이 보이는가 — 테두리를 못 찾아도 '사용자가 장표를 비추고 있다' 고 볼 단서.
    /// 글자 한두 줄(간판 · 공책 귀퉁이)은 빼려고 묶음이 화면의 `minArea` 이상이어야 한다.
    public static func slideText(in image: CIImage, minArea: CGFloat = 0.04) -> Quad? {
        let extent = image.extent
        let source = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        guard let cluster = textCluster(in: source), area(cluster) >= minArea else { return nil }
        return cluster
    }

    /// 글자 줄들을 감싼 네모(정규화). 장표는 글자가 모인 곳이다 — 가장 큰 글자 줄 근처의 줄들만 묶는다.
    static func textCluster(in image: CIImage) -> Quad? {
        let request = VNDetectTextRectanglesRequest()
        try? VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        let boxes = (request.results ?? []).map(\.boundingBox)
        guard let anchor = boxes.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        // 가장 큰 줄에서 줄 높이 몇 배 안에 이어진 줄들만(다른 화면 · 칠판 글자는 뺀다)
        var cluster = anchor
        var changed = true
        while changed {
            changed = false
            for b in boxes where !cluster.contains(b) {
                let gap = cluster.insetBy(dx: -3 * anchor.height, dy: -3 * anchor.height)
                if gap.intersects(b) { cluster = cluster.union(b); changed = true }
            }
        }
        // Vision 은 왼쪽 아래 원점 → 왼쪽 위
        let r = cluster
        return Quad(topLeft: CGPoint(x: r.minX, y: 1 - r.maxY), topRight: CGPoint(x: r.maxX, y: 1 - r.maxY),
                    bottomRight: CGPoint(x: r.maxX, y: 1 - r.minY), bottomLeft: CGPoint(x: r.minX, y: 1 - r.minY))
    }

    static func rectangles(in image: CIImage) -> [Quad] {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.1
        request.minimumConfidence = 0.5
        request.maximumObservations = 8
        request.quadratureTolerance = 30
        try? VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        return request.results?.map(quad(from:)) ?? []
    }

    /// Vision 은 왼쪽 아래 원점 → 왼쪽 위 원점으로.
    static func quad(from o: VNRectangleObservation) -> Quad {
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
        return Quad(topLeft: flip(o.topLeft), topRight: flip(o.topRight),
                    bottomRight: flip(o.bottomRight), bottomLeft: flip(o.bottomLeft))
    }

    // MARK: - 고르기 (이미지 없이 시험할 수 있게 떼어 둔다)

    /// 장표 화면으로 볼 가로 : 세로 범위. 16:9 · 16:10 · 4:3 장표가 비스듬히 찍혀도 들어온다.
    /// 화면을 둘러싼 수납장 · 벽 칸(거의 정사각형)은 빠진다.
    public static let screenRatio: ClosedRange<CGFloat> = 1.15...2.6
    /// 문서 감지 영역을 이만큼 이상 감싸야 '그 화면을 담은 네모'로 본다.
    public static let containThreshold: CGFloat = 0.97
    /// 직전 네모와 이만큼 가까우면 같은 네모로 본다(정규화 좌표, 모서리 하나의 최대 거리).
    public static let sameQuadTolerance: CGFloat = 0.06

    /// - Parameters:
    ///   - rects: 네모 감지 후보(정규화, 왼쪽 위 원점)
    ///   - document: 문서 감지가 가리킨 영역(없으면 nil)
    ///   - aspect: 이미지 가로/세로 — 정규화 좌표를 실제 비율로 되돌린다
    ///   - previous: 직전에 고른 네모
    ///   - anchor: 사용자가 누른 점. 그 점을 담은 후보만 놓고 고른다 — 담은 것이 없으면 nil
    ///     (누른 곳과 다른 데에 테두리가 잡히면 더 헷갈린다. 노출이 화면에 맞춰지면 곧 잡힌다).
    ///   - focal: 렌즈의 초점 거리 — 실제 직사각형을 찍어 나올 수 없는 모양은 후보에서 뺀다.
    public static func pick(rects: [Quad], document: Quad?, aspect: CGFloat, previous: Quad? = nil, anchor: CGPoint? = nil,
                            focal: CGFloat = Quad.defaultFocal) -> Quad? {
        if let anchor {
            let hit = rects.filter { contains($0, anchor) }
            let documentHit = document.flatMap { contains($0, anchor) ? $0 : nil }
            guard !hit.isEmpty || documentHit != nil else { return nil }
            return pick(rects: hit, document: documentHit, aspect: aspect, previous: previous, focal: focal)
        }
        let candidates = rects.filter { area($0) >= 0.01 && isSlideShape($0, aspect: aspect, focal: focal) }
        let document = document.flatMap { isSlideShape($0, aspect: aspect, focal: focal) ? $0 : nil }
        let screens = candidates.filter { screenRatio.contains(ratio(of: $0, aspect: aspect)) }

        // 화면처럼 생긴 네모가 하나도 없으면 예전처럼 가장 큰 네모(종이 문서 · 세로 화면 등).
        guard !screens.isEmpty else {
            if let document { return document }
            return candidates.max { area($0) < area($1) }
        }

        var accepted = screens
        if let document {
            let containing = screens.filter { coverage(of: document, by: $0) >= containThreshold }
            if !containing.isEmpty {
                accepted = containing
            } else if let overlapping = screens.max(by: { iou($0, document) < iou($1, document) }),
                      iou(overlapping, document) >= 0.6 {
                accepted = [overlapping]
            } else if screenRatio.contains(ratio(of: document, aspect: aspect)) {
                // 네모 감지가 화면 테두리를 못 찾았다 — 문서 감지 영역을 그대로 쓴다.
                return sticky(document, previous: previous)
            }
        }

        if let previous, let same = accepted.min(by: { maxCornerDelta($0, previous) < maxCornerDelta($1, previous) }),
           maxCornerDelta(same, previous) < sameQuadTolerance {
            return same
        }
        // 문서 영역을 감싼 것 가운데서는 가장 작은 것(화면 바깥 테두리 · 가구가 아니라 화면 자체),
        // 문서 감지가 없으면 가장 큰 것.
        if document != nil {
            return accepted.min { area($0) < area($1) }
        }
        return accepted.max { area($0) < area($1) }
    }

    private static func sticky(_ quad: Quad, previous: Quad?) -> Quad {
        if let previous, maxCornerDelta(quad, previous) < sameQuadTolerance / 3 { return previous }
        return quad
    }

    // MARK: - 기하

    /// 장표가 될 수 있는 모양인가 — 볼록하고, 실제 직사각형을 어느 방향에서 찍으면 이렇게 보일 수 있다.
    /// 작은 네모일수록 모서리 몇 픽셀의 흔들림이 각도를 크게 흔드니, 크기에 맞춰 봐주는 각도를 넓힌다.
    public static func isSlideShape(_ q: Quad, aspect: CGFloat, focal: CGFloat = Quad.defaultFocal) -> Bool {
        guard isConvex(q) else { return false }
        let smallness = max(1, (1.0 / 6 / Double(max(area(q), 0.01))).squareRoot())
        let tolerance = min(15, Quad.rectangleTolerance * smallness)
        return q.isRectangleView(imageSize: CGSize(width: aspect, height: 1), focal: focal, tolerance: tolerance)
    }

    /// 비스듬히 찍힌 네모의 가로 : 세로(마주 보는 변 길이의 평균으로).
    public static func ratio(of q: Quad, aspect: CGFloat) -> CGFloat {
        func d(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * aspect, a.y - b.y) }
        let width = (d(q.topLeft, q.topRight) + d(q.bottomLeft, q.bottomRight)) / 2
        let height = (d(q.topLeft, q.bottomLeft) + d(q.topRight, q.bottomRight)) / 2
        return height > 0 ? width / height : 0
    }

    public static func area(_ q: Quad) -> CGFloat {
        let p = points(q)
        var s: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4]
            s += a.x * b.y - b.x * a.y
        }
        return abs(s) / 2
    }

    /// `inner` 안쪽의 고르게 뿌린 점 가운데 `outer` 안에 드는 비율.
    public static func coverage(of inner: Quad, by outer: Quad) -> CGFloat {
        let samples = 9
        var hits = 0
        for i in 0..<samples {
            for j in 0..<samples {
                let u = 0.05 + 0.9 * CGFloat(i) / CGFloat(samples - 1)
                let v = 0.05 + 0.9 * CGFloat(j) / CGFloat(samples - 1)
                if contains(outer, point(in: inner, u: u, v: v)) { hits += 1 }
            }
        }
        return CGFloat(hits) / CGFloat(samples * samples)
    }

    /// 대강의 겹침 비율(교집합 / 합집합). 서로 감싸는 비율로 넓이를 어림한다.
    public static func iou(_ a: Quad, _ b: Quad) -> CGFloat {
        let areaA = area(a), areaB = area(b)
        let intersection = coverage(of: a, by: b) * areaA
        let union = areaA + areaB - intersection
        return union > 0 ? intersection / union : 0
    }

    public static func maxCornerDelta(_ a: Quad, _ b: Quad) -> CGFloat {
        zip(points(a), points(b)).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? .greatestFiniteMagnitude
    }

    private static func points(_ q: Quad) -> [CGPoint] { [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft] }

    /// 네모 안의 한 점(u: 왼→오, v: 위→아래).
    private static func point(in q: Quad, u: CGFloat, v: CGFloat) -> CGPoint {
        let top = CGPoint(x: q.topLeft.x + (q.topRight.x - q.topLeft.x) * u, y: q.topLeft.y + (q.topRight.y - q.topLeft.y) * u)
        let bottom = CGPoint(x: q.bottomLeft.x + (q.bottomRight.x - q.bottomLeft.x) * u, y: q.bottomLeft.y + (q.bottomRight.y - q.bottomLeft.y) * u)
        return CGPoint(x: top.x + (bottom.x - top.x) * v, y: top.y + (bottom.y - top.y) * v)
    }

    private static func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
    }

    public static func contains(_ q: Quad, _ p: CGPoint) -> Bool {
        let pts = points(q)
        var sign: CGFloat = 0
        for i in 0..<4 {
            let c = cross(pts[i], pts[(i + 1) % 4], p)
            if c == 0 { continue }
            if sign == 0 { sign = c } else if (c > 0) != (sign > 0) { return false }
        }
        return true
    }

    static func isConvex(_ q: Quad) -> Bool {
        let pts = points(q)
        var sign: CGFloat = 0
        for i in 0..<4 {
            let c = cross(pts[i], pts[(i + 1) % 4], pts[(i + 2) % 4])
            if c == 0 { return false }
            if sign == 0 { sign = c } else if (c > 0) != (sign > 0) { return false }
        }
        return true
    }
}
