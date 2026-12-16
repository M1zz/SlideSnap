import CoreGraphics

/// 장표의 네 변을 직선으로 맞춰 모서리를 구한다.
///
/// Vision 의 네모 감지는 네 모서리가 다 보여야 한다. 앞사람 머리에 모서리가 가리거나 폰을 가까이 대
/// 모서리가 화면 밖으로 나가면 아예 못 찾는다. 여기서는 어림한 자리(`seed`)의 각 변에서 바깥으로 선을 쏘아
/// '장표 바탕이 끝나는 계단'을 찾고, 그 점들에 직선을 맞춘다(가린 곳의 점은 RANSAC 이 떨군다).
/// 네 직선이 만나는 곳이 모서리라, 가린 모서리 · 화면 밖 모서리도 나온다.
/// 한 변이 통째로 화면 밖이면 그 변은 화면 가장자리로 둔다(보이는 만큼 담는다).
public enum EdgeFit {

    /// - Parameters:
    ///   - image: 회색 그림(긴 변 512 안팎)
    ///   - seed: 장표가 있을 법한 자리(정규화, 왼쪽 위 원점)
    ///   - outwardOnly: 씨앗이 장표 안쪽에 있다(글자 묶음 · 누른 점) — 바깥으로만 찾는다.
    ///     아니면 씨앗 변 양쪽에서 가장 가까운 계단을 찾는다(어림한 테두리를 다듬을 때).
    /// - Returns: 맞춘 네모. 변 하나라도 맞추지 못하면 nil.
    public static func fit(_ image: GrayImage, seed: Quad, outwardOnly: Bool = false) -> Quad? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }
        let corners = [seed.topLeft, seed.topRight, seed.bottomRight, seed.bottomLeft].map(px)
        let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)

        var lines: [Line] = []
        for k in 0..<4 {
            let a = corners[k], b = corners[(k + 1) % 4]
            guard let line = fitSide(image, from: a, to: b, center: center, outwardOnly: outwardOnly) else { return nil }
            lines.append(line)
        }
        // 변 k 와 변 k-1 이 만나는 곳이 모서리 k (위 · 오른 · 아래 · 왼 순서의 변 → 왼위 · 오른위 · 오른아래 · 왼아래)
        var points: [CGPoint] = []
        for k in 0..<4 {
            guard let p = lines[(k + 3) % 4].intersection(lines[k]) else { return nil }
            points.append(CGPoint(x: p.x / w, y: p.y / h))
        }
        let quad = Quad(topLeft: points[0], topRight: points[1], bottomRight: points[2], bottomLeft: points[3])
        // 화면에서 너무 멀리 나간 모서리 · 뒤집힌 네모는 잘못 맞춘 것이다.
        guard points.allSatisfy({ (-0.25...1.25).contains($0.x) && (-0.25...1.25).contains($0.y) }),
              ScreenDetector.isConvex(quad), ScreenDetector.area(quad) >= 0.01 else { return nil }
        return quad
    }

    /// 네모의 변이 실제 계단 위에 놓였는지 — 네 변 위 점마다 안팎 밝기 차이를 재서, 변마다 가운데 값의 평균.
    /// 화면 밖이라 잴 수 없는 변은 빼고 평균한다(화면 가장자리까지 담은 네모가 손해 보지 않게).
    /// 장표 안을 가로지르는 엉뚱한 변은 낮게, 장표 테두리를 따라가는 변은 높게 나온다(일부가 가려도 가운데 값은 버틴다).
    public static func support(_ image: GrayImage, _ quad: Quad) -> Double {
        let corners = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        var total = 0.0, measured = 0
        for k in 0..<4 {
            guard let step = sideSupport(image, from: corners[k], to: corners[(k + 1) % 4], inside: center) else {
                continue   // 통째로 화면 밖인 변은 따지지 않는다
            }
            total += step
            measured += 1
        }
        return measured >= 2 ? total / Double(measured) : 0
    }

    /// 한 변(정규화 좌표 a→b) 위 점마다 안팎 밝기 차이를 재서 가운데 값. `inside` 는 네모 안쪽의 한 점.
    /// 화면 밖이라 잴 수 없으면 nil.
    static func sideSupport(_ image: GrayImage, from a: CGPoint, to b: CGPoint, inside: CGPoint) -> Double? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let a = CGPoint(x: a.x * w, y: a.y * h), b = CGPoint(x: b.x * w, y: b.y * h)
        let center = CGPoint(x: inside.x * w, y: inside.y * h)
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 1 else { return 0 }
        var normal = CGPoint(x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        if (mid.x - center.x) * normal.x + (mid.y - center.y) * normal.y < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
        var steps: [Double] = []
        for i in 0..<16 {
            let t = 0.1 + 0.8 * CGFloat(i) / 15
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            var inside = 0.0, outside = 0.0, n = 0.0
            for d in 2...(window + 1) {
                let o = CGPoint(x: p.x + normal.x * CGFloat(d), y: p.y + normal.y * CGFloat(d))
                let q = CGPoint(x: p.x - normal.x * CGFloat(d), y: p.y - normal.y * CGFloat(d))
                guard o.x >= 0, o.y >= 0, o.x <= w - 1, o.y <= h - 1, q.x >= 0, q.y >= 0, q.x <= w - 1, q.y <= h - 1 else { continue }
                outside += sample(image, o.x, o.y); inside += sample(image, q.x, q.y); n += 1
            }
            if n > 0 { steps.append(abs(outside - inside) / n) }
        }
        guard !steps.isEmpty else { return nil }
        return steps.sorted()[steps.count / 2]
    }

    // MARK: - 한 변

    /// 변 위에서 고르게 뽑은 자리마다 바깥으로 선을 쏘아 계단을 찾고, 그 점들에 직선을 맞춘다.
    private static func fitSide(_ image: GrayImage, from a: CGPoint, to b: CGPoint, center: CGPoint, outwardOnly: Bool) -> Line? {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 8 else { return nil }
        let along = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        var normal = CGPoint(x: -along.y, y: along.x)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        if (mid.x - center.x) * normal.x + (mid.y - center.y) * normal.y < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }

        let w = CGFloat(image.width), h = CGFloat(image.height)
        let diagonal = hypot(w, h)
        // 안쪽으로는 변 길이의 일부만, 바깥으로는 씨앗이 안쪽이면 화면 끝까지 본다.
        let inward: CGFloat = outwardOnly ? 0 : min(0.12 * diagonal, 0.3 * length)
        let outward: CGFloat = outwardOnly ? diagonal : min(0.12 * diagonal, 0.3 * length)

        var found: [CGPoint] = []
        var leftImage = 0, rays = 0
        let samples = 20
        for i in 0..<samples {
            let t = 0.1 + 0.8 * CGFloat(i) / CGFloat(samples - 1)
            let origin = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            rays += 1
            switch step(image, origin: origin, normal: normal, inward: inward, outward: outward) {
            case .edge(let p): found.append(p)
            case .leftImage: leftImage += 1
            case .none: break
            }
        }
        // 선 대부분이 계단 없이 화면 밖으로 나갔다 — 이 변은 화면 밖에 있다. 화면 가장자리를 변으로 둔다.
        if leftImage * 2 > rays, found.count < samples / 3 {
            return Line.border(facing: normal, width: w, height: h)
        }
        return Line.ransac(found, tolerance: max(1.5, 0.004 * diagonal), minInliers: samples / 4)
    }

    private enum Step { case edge(CGPoint), leftImage, none }

    /// 계단 너비(픽셀). 글자 획(2~5px)은 양쪽 창이 모두 바탕이라 계단으로 잡히지 않는다.
    private static let window = 6

    /// 선을 따라 밝기를 읽어, 한쪽 창과 다른 쪽 창의 평균이 가장 크게 다른 자리를 찾는다.
    /// 바깥만 볼 때는 '장표 바탕에서 처음 벗어나는' 큰 계단을, 양쪽을 볼 때는 씨앗에 가장 가까운 큰 계단을 고른다.
    private static func step(_ image: GrayImage, origin: CGPoint, normal: CGPoint, inward: CGFloat, outward: CGFloat) -> Step {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let start = -Int(inward.rounded()), end = Int(outward.rounded())
        var values: [Double] = []
        var offsets: [Int] = []
        var exited = false
        for s in start...end {
            let x = origin.x + normal.x * CGFloat(s), y = origin.y + normal.y * CGFloat(s)
            guard x >= 0, y >= 0, x <= w - 1, y <= h - 1 else {
                if s > 0 { exited = true; break } else { continue }
            }
            values.append(sample(image, x, y))
            offsets.append(s)
        }
        let n = values.count, k = window
        guard n > 2 * k + 2 else { return exited ? .leftImage : .none }
        // 누적합으로 창 평균을 빨리 구한다.
        var prefix = [0.0]
        for v in values { prefix.append(prefix.last! + v) }
        func mean(_ i: Int, _ j: Int) -> Double { (prefix[j] - prefix[i]) / Double(j - i) }
        var scores = [Double](repeating: 0, count: n)
        for i in k..<(n - k) {
            scores[i] = abs(mean(i, i + k) - mean(i - k, i))
        }
        guard let best = scores.max(), best >= 18 else { return exited ? .leftImage : .none }
        // 충분히 큰 계단(가장 큰 것의 절반 이상)들의 봉우리 가운데 씨앗에 가장 가까운 것.
        var chosen: Int?
        for i in k..<(n - k) where scores[i] >= max(18, 0.5 * best)
            && scores[i] >= scores[i - 1] && scores[i] >= scores[i + 1] {
            if chosen == nil || abs(offsets[i]) < abs(offsets[chosen!]) { chosen = i }
        }
        guard let i = chosen else { return .none }
        let s = CGFloat(offsets[i])
        return .edge(CGPoint(x: origin.x + normal.x * s, y: origin.y + normal.y * s))
    }

    private static func sample(_ image: GrayImage, _ x: CGFloat, _ y: CGFloat) -> Double {
        let x0 = Int(x), y0 = Int(y)
        let x1 = min(x0 + 1, image.width - 1), y1 = min(y0 + 1, image.height - 1)
        let fx = Double(x - CGFloat(x0)), fy = Double(y - CGFloat(y0))
        let top = Double(image[x0, y0]) * (1 - fx) + Double(image[x1, y0]) * fx
        let bottom = Double(image[x0, y1]) * (1 - fx) + Double(image[x1, y1]) * fx
        return top * (1 - fy) + bottom * fy
    }
}

/// 직선 a·x + b·y = c (a² + b² = 1).
struct Line {
    var a: CGFloat, b: CGFloat, c: CGFloat

    init?(through p: CGPoint, _ q: CGPoint) {
        let dx = q.x - p.x, dy = q.y - p.y
        let d = hypot(dx, dy)
        guard d > 1e-6 else { return nil }
        a = -dy / d; b = dx / d; c = a * p.x + b * p.y
    }

    init(a: CGFloat, b: CGFloat, c: CGFloat) { self.a = a; self.b = b; self.c = c }

    func distance(_ p: CGPoint) -> CGFloat { abs(a * p.x + b * p.y - c) }

    func intersection(_ o: Line) -> CGPoint? {
        let det = a * o.b - b * o.a
        guard abs(det) > 1e-6 else { return nil }
        return CGPoint(x: (c * o.b - b * o.c) / det, y: (a * o.c - c * o.a) / det)
    }

    /// 바깥 방향 `normal` 쪽의 화면 가장자리(가장 가까운 축).
    static func border(facing normal: CGPoint, width: CGFloat, height: CGFloat) -> Line {
        if abs(normal.x) > abs(normal.y) {
            return normal.x > 0 ? Line(a: 1, b: 0, c: width - 1) : Line(a: 1, b: 0, c: 0)
        }
        return normal.y > 0 ? Line(a: 0, b: 1, c: height - 1) : Line(a: 0, b: 1, c: 0)
    }

    /// 점들 가운데 가장 많은 점을 지나는 직선을 고르고(두 점씩 모두 시험), 그 점들로 다시 맞춘다.
    static func ransac(_ points: [CGPoint], tolerance: CGFloat, minInliers: Int) -> Line? {
        guard points.count >= 2 else { return nil }
        var best: [CGPoint] = []
        for i in 0..<points.count {
            for j in (i + 1)..<points.count {
                guard let line = Line(through: points[i], points[j]) else { continue }
                let inliers = points.filter { line.distance($0) <= tolerance }
                if inliers.count > best.count { best = inliers }
            }
        }
        guard best.count >= max(2, minInliers) else { return nil }
        return leastSquares(best)
    }

    /// 점들에 가장 잘 맞는 직선(주성분 방향).
    static func leastSquares(_ points: [CGPoint]) -> Line? {
        let n = CGFloat(points.count)
        let mx = points.map(\.x).reduce(0, +) / n, my = points.map(\.y).reduce(0, +) / n
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for p in points {
            sxx += (p.x - mx) * (p.x - mx); syy += (p.y - my) * (p.y - my); sxy += (p.x - mx) * (p.y - my)
        }
        // 흩어짐이 가장 큰 방향이 직선 방향이다.
        let angle = 0.5 * atan2(2 * sxy, sxx - syy)
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        return Line(through: CGPoint(x: mx, y: my), CGPoint(x: mx + direction.x, y: my + direction.y))
    }
}
