import CoreGraphics
import CoreImage
import CoreText
import Foundation
@testable import SlideScanning

/// 강의실 장면을 그려 만든다 — 정답 모서리를 알고 있는 사진.
/// 실제 사진만큼 다양하지는 않지만, 감지가 자주 틀리는 모양(가린 모서리 · 화면 밖 · 흐린 벽 · 가구)을
/// 하나씩 떼어 시험할 수 있다. 모서리는 왼쪽 위 원점, 0...1.
struct LectureScene {
    var name: String
    /// 장표가 놓인 자리(정답)
    var screen: Quad
    /// 바탕(벽) 밝기 0...1
    var wall: CGFloat = 0.35
    /// 장표 둘레 테두리(TV · 모니터 베젤). nil = 벽에 비친 장표
    var bezel: CGFloat? = 0.05
    /// 장표 바탕 · 글자 밝기
    var slideBackground: CGFloat = 0.96
    var slideInk: CGFloat = 0.1
    /// 테두리 바깥의 큰 네모(수납장)
    var cabinet: Quad?
    /// 앞사람 머리(정규화 중심 x, 반지름) — 아래에서 올라와 장표를 가린다
    var heads: [(x: CGFloat, r: CGFloat)] = []
    /// 흐림(픽셀)
    var blur: CGFloat = 0.6
    /// 아래 변이 가려 보이지 않는다 — 위 두 모서리와 양옆 변만 따진다(아래 모서리는 양옆 변 위 어디든).
    var bottomHidden = false
    /// 센서 잡음 세기(0...1 밝기 표준편차 근사). 어두운 강의실일수록 크다.
    var noise: CGFloat = 0.03

    static let size = CGSize(width: 1024, height: 768)

    /// 찾은 네모가 정답에서 벗어난 정도(정규화).
    func error(of found: Quad, truth: Quad) -> CGFloat {
        guard bottomHidden else { return ScreenDetector.maxCornerDelta(found, truth) }
        func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
            let dx = b.x - a.x, dy = b.y - a.y
            return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / hypot(dx, dy)
        }
        let top = max(hypot(found.topLeft.x - truth.topLeft.x, found.topLeft.y - truth.topLeft.y),
                      hypot(found.topRight.x - truth.topRight.x, found.topRight.y - truth.topRight.y))
        let sides = max(distance(found.bottomLeft, from: truth.topLeft, to: truth.bottomLeft),
                        distance(found.bottomRight, from: truth.topRight, to: truth.bottomRight))
        // 아래 모서리가 가린 곳보다 너무 위면(글자를 잘라 먹으면) 틀린 것
        let tooShort = max(0, 0.5 - min(found.bottomLeft.y, found.bottomRight.y))
        return max(top, sides, tooShort)
    }

    /// 찾아야 할 네모. 변 하나가 통째로 화면 밖이면 그 변 대신 화면 가장자리까지 — 안 보이는 모서리는 알 수 없다.
    var expected: Quad {
        var c = [screen.topLeft, screen.topRight, screen.bottomRight, screen.bottomLeft]
        func lineY(_ p: CGPoint, _ q: CGPoint, y: CGFloat) -> CGPoint {
            CGPoint(x: p.x + (q.x - p.x) * (y - p.y) / (q.y - p.y), y: y)
        }
        if c[2].y > 1, c[3].y > 1 {   // 아래 변이 화면 밖
            c[2] = lineY(c[1], c[2], y: 1); c[3] = lineY(c[0], c[3], y: 1)
        }
        return Quad(topLeft: c[0], topRight: c[1], bottomRight: c[2], bottomLeft: c[3])
    }

    /// - Parameters:
    ///   - seed: 잡음 무늬 — 프레임마다 달리 주면 실시간 영상처럼 된다.
    ///   - shake: 손 떨림(정규화 이동)
    func render(seed: Int = 0, shake: CGPoint = .zero) -> CIImage {
        var scene = self
        if shake != .zero {
            func move(_ q: Quad) -> Quad {
                func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + shake.x, y: p.y + shake.y) }
                return Quad(topLeft: m(q.topLeft), topRight: m(q.topRight), bottomRight: m(q.bottomRight), bottomLeft: m(q.bottomLeft))
            }
            scene.screen = move(screen)
            scene.cabinet = cabinet.map(move)
            scene.shake = .zero
        }
        return scene.draw(seed: seed)
    }

    private var shake: CGPoint = .zero

    private func draw(seed: Int) -> CIImage {
        let w = Int(Self.size.width), h = Int(Self.size.height)
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // CG 는 왼쪽 아래 원점 — 정규화(왼쪽 위) 점을 바꿔 그린다.
        func p(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x * CGFloat(w), y: (1 - q.y) * CGFloat(h)) }
        func fill(_ quad: Quad, gray: CGFloat) {
            ctx.setFillColor(gray: gray, alpha: 1)
            ctx.beginPath()
            ctx.move(to: p(quad.topLeft)); ctx.addLine(to: p(quad.topRight))
            ctx.addLine(to: p(quad.bottomRight)); ctx.addLine(to: p(quad.bottomLeft)); ctx.closePath()
            ctx.fillPath()
        }
        // 벽: 위가 조금 밝은 그러데이션
        for y in 0..<h {
            let g = wall + 0.08 * CGFloat(y) / CGFloat(h)
            ctx.setFillColor(gray: g, alpha: 1)
            ctx.fill(CGRect(x: 0, y: y, width: w, height: 1))
        }
        if let cabinet { fill(cabinet, gray: 0.42) }
        if let bezel { fill(screen.expanded(by: 0.018), gray: bezel) }
        var base = CIImage(cgImage: ctx.makeImage()!)

        // 장표를 그려 원근으로 얹는다.
        let slide = Self.slideImage(background: slideBackground, ink: slideInk)
        func ci(_ q: CGPoint) -> CIVector { CIVector(cgPoint: CGPoint(x: q.x * CGFloat(w), y: (1 - q.y) * CGFloat(h))) }
        let warped = slide.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": ci(screen.topLeft), "inputTopRight": ci(screen.topRight),
            "inputBottomRight": ci(screen.bottomRight), "inputBottomLeft": ci(screen.bottomLeft),
        ])
        base = warped.composited(over: base).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))

        // 앞사람 머리
        if !heads.isEmpty {
            let over = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            over.setFillColor(gray: 0.12, alpha: 1)
            for head in heads {
                let r = head.r * CGFloat(w)
                let cx = head.x * CGFloat(w)
                over.fillEllipse(in: CGRect(x: cx - r, y: -r * 0.6, width: 2 * r, height: 2.4 * r))
            }
            base = CIImage(cgImage: over.makeImage()!).composited(over: base)
        }
        base = base.applyingGaussianBlur(sigma: Double(blur)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        guard noise > 0 else { return base }
        // 센서 잡음: 무작위 무늬를 씨앗마다 다른 자리에서 잘라 더한다.
        let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(translationX: CGFloat(seed * 131 % 997), y: CGFloat(seed * 71 % 991)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: noise * 2, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: noise * 2, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: noise * 2, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: -noise, y: -noise, z: -noise, w: 0),
            ])
            .cropped(to: base.extent)
        return grain.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: base])
            .cropped(to: base.extent)
    }

    /// 1600×900 장표: 제목 한 줄, 글머리 네 줄, 색 막대 하나.
    static func slideImage(background: CGFloat, ink: CGFloat) -> CIImage {
        let w = 1600, h = 900
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: background, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.2, green: 0.45, blue: 0.8, alpha: 1)
        ctx.fill(CGRect(x: 120, y: 690, width: 220, height: 14))
        let lines: [(String, CGFloat, CGFloat)] = [
            ("Photosynthesis overview", 84, 740),
            ("Light reactions make ATP and NADPH", 48, 560),
            ("The Calvin cycle fixes carbon dioxide", 48, 470),
            ("Chlorophyll absorbs red and blue light", 48, 380),
            ("Oxygen is released as a by-product", 48, 290),
        ]
        for (text, size, y) in lines {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let color = CGColor(gray: ink, alpha: 1)
            let attr = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ])
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: 120, y: y)
            CTLineDraw(line, ctx)
        }
        return CIImage(cgImage: ctx.makeImage()!)
    }
}

extension Quad {
    /// 가운데에서 바깥으로 `amount`(정규화) 만큼 넓힌 네모 — 베젤 그리기용.
    func expanded(by amount: CGFloat) -> Quad {
        let c = CGPoint(x: (topLeft.x + topRight.x + bottomRight.x + bottomLeft.x) / 4,
                        y: (topLeft.y + topRight.y + bottomRight.y + bottomLeft.y) / 4)
        func push(_ p: CGPoint) -> CGPoint {
            let dx = p.x - c.x, dy = p.y - c.y
            let d = max(hypot(dx, dy), 0.0001)
            return CGPoint(x: p.x + dx / d * amount, y: p.y + dy / d * amount)
        }
        return Quad(topLeft: push(topLeft), topRight: push(topRight), bottomRight: push(bottomRight), bottomLeft: push(bottomLeft))
    }

    static func q(_ tl: (CGFloat, CGFloat), _ tr: (CGFloat, CGFloat), _ br: (CGFloat, CGFloat), _ bl: (CGFloat, CGFloat)) -> Quad {
        Quad(topLeft: CGPoint(x: tl.0, y: tl.1), topRight: CGPoint(x: tr.0, y: tr.1),
             bottomRight: CGPoint(x: br.0, y: br.1), bottomLeft: CGPoint(x: bl.0, y: bl.1))
    }
}

extension LectureScene {
    /// 강의실에서 자주 만나는 장면들.
    static let all: [LectureScene] = [
        LectureScene(name: "정면 · 또렷", screen: .q((0.2, 0.2), (0.8, 0.2), (0.8, 0.72), (0.2, 0.72))),
        LectureScene(name: "비스듬히", screen: .q((0.15, 0.22), (0.78, 0.1), (0.82, 0.8), (0.12, 0.66))),
        LectureScene(name: "앞사람 머리에 아래가 가림", screen: .q((0.2, 0.18), (0.8, 0.18), (0.8, 0.74), (0.2, 0.74)),
                     heads: [(0.3, 0.11), (0.55, 0.13), (0.78, 0.1)]),
        LectureScene(name: "왼쪽 아래 모서리가 화면 밖", screen: .q((0.03, 0.2), (0.75, 0.16), (0.78, 0.8), (-0.04, 0.92))),
        LectureScene(name: "벽에 흐리게 비친 장표(테두리 없음)", screen: .q((0.18, 0.15), (0.82, 0.17), (0.8, 0.7), (0.2, 0.68)),
                     wall: 0.62, bezel: nil, slideBackground: 0.85),
        LectureScene(name: "수납장 속 TV", screen: .q((0.32, 0.38), (0.62, 0.36), (0.62, 0.62), (0.32, 0.63)),
                     cabinet: .q((0.24, 0.22), (0.7, 0.2), (0.7, 0.9), (0.24, 0.9))),
        LectureScene(name: "멀리 작게", screen: .q((0.42, 0.3), (0.62, 0.3), (0.62, 0.45), (0.42, 0.45))),
        LectureScene(name: "가까이 꽉 차게", screen: .q((0.02, 0.04), (0.98, 0.03), (0.97, 0.95), (0.03, 0.96)), bezel: nil),
        LectureScene(name: "머리 여럿이 아래 3분의 1을 가림", screen: .q((0.18, 0.12), (0.82, 0.12), (0.82, 0.7), (0.18, 0.7)),
                     heads: [(0.22, 0.15), (0.45, 0.17), (0.68, 0.16), (0.9, 0.14)], bottomHidden: true),
        LectureScene(name: "아래 두 모서리가 화면 밖", screen: .q((0.08, 0.3), (0.92, 0.28), (0.95, 1.12), (0.05, 1.1))),
        LectureScene(name: "어두운 강의실 · 잡음 큼", screen: .q((0.25, 0.25), (0.75, 0.24), (0.76, 0.62), (0.24, 0.63)),
                     wall: 0.12, bezel: 0.04, slideBackground: 0.7, slideInk: 0.15, noise: 0.09),
        LectureScene(name: "어두운 장표 · 검은 테두리", screen: .q((0.2, 0.2), (0.8, 0.22), (0.79, 0.72), (0.21, 0.7)),
                     slideBackground: 0.12, slideInk: 0.95),
    ]
}
