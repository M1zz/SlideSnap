//
//  ScreenPinView.swift
//  SlideSnap
//
//  "어느 게 장표인가요?" — 화면에 보이는 네모 가운데 장표를 한 번 눌러 고르고, 맞는 게 없으면 모서리를 끌어 맞춘다.
//  정한 자리는 카메라가 따라간다(→ CameraController.pin). 테두리가 안 보이는 어두운 장표 · 비슷한 네모가 여럿인 장면에서
//  기계가 맞힐 수 없는 것을 사람이 한 번 알려 주고, 그 뒤로는 세미나 내내 그 자리로 찍는다.
//

#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import SlideSnapModels

/// 감지 프레임의 정규화 좌표(0...1, 왼쪽 위 원점)와 aspectFill 프리뷰의 화면 좌표를 오간다.
enum PreviewMapping {
    /// 프리뷰가 화면을 채우려고 늘린 그림의 자리.
    private static func drawn(_ aspect: CGFloat, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
        if aspect > size.width / size.height {
            let w = size.height * aspect      // 그림이 더 넓다 → 높이를 맞추고 좌우를 자른다
            return CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height)
        }
        let h = size.width / aspect
        return CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)
    }

    static func toView(_ p: CGPoint, aspect: CGFloat, in size: CGSize) -> CGPoint {
        let r = drawn(aspect, in: size)
        return CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height)
    }

    static func toNormalized(_ p: CGPoint, aspect: CGFloat, in size: CGSize) -> CGPoint? {
        let r = drawn(aspect, in: size)
        guard r.width > 0, r.height > 0 else { return nil }
        return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height)
    }
}

struct ScreenPinView: View {
    @ObservedObject var detection: LiveDetection
    /// 정했다 — 이 자리를 따라가며 찍는다.
    let onPin: (Quad) -> Void
    /// 정해 둔 자리를 풀고 다시 스스로 찾는다(정해 둔 자리가 있을 때만 보인다).
    let onUnpin: () -> Void
    let onCancel: () -> Void

    /// 고른(그리고 끌어 맞추는) 자리. 처음엔 없다 — 후보 네모가 보이고, 하나를 누르면 생긴다.
    @State private var selected: Quad?
    /// 끌기 시작할 때의 모서리 자리(끄는 거리만큼 옮긴다 — 손가락이 모서리를 가리지 않게 그 자리에서 잡아도 된다).
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.black.opacity(0.25)
                    .contentShape(Rectangle())
                    .onTapGesture { location in choose(at: location, in: size) }

                if let selected {
                    editor(selected, in: size)
                } else {
                    ForEach(Array(detection.candidates.enumerated()), id: \.offset) { _, quad in
                        outline(quad, in: size)
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round, dash: [8, 6]))
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { footer }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("어느 게 장표인가요?")
                .font(.headline)
            Text("네모를 눌러 고르고, 모서리를 끌어 맞추세요")
                .font(.subheadline)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .padding(.top, 12)
        .padding(.horizontal)
        .allowsHitTesting(false)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("취소", action: onCancel)
                .buttonStyle(.bordered)
                .tint(.white)
            if detection.isPinned {
                Button("자동으로 찾기", action: onUnpin)
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
            Button {
                if let selected { onPin(selected) }
            } label: {
                Text("이 자리로 찍기")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(selected == nil)
        }
        .controlSize(.large)
        .padding()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// 누른 자리를 담은 후보 가운데 가장 작은 것(안쪽 창 · 화면 전체가 겹쳐 있으면 누른 데에 가까운 쪽).
    /// 담은 게 없으면 누른 자리에 장표 모양 네모를 하나 놓는다 — 모서리를 끌어 맞추면 된다.
    private func choose(at location: CGPoint, in size: CGSize) {
        guard let point = PreviewMapping.toNormalized(location, aspect: detection.aspect, in: size) else { return }
        let hit = detection.candidates
            .filter { ScreenDetector.contains($0, point) }
            .min { ScreenDetector.area($0) < ScreenDetector.area($1) }
        let quad = hit ?? Self.box(around: point, aspect: detection.aspect)
        withAnimation(.snappy) { selected = quad }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 누른 점을 가운데로 한, 화면 너비 절반쯤의 16:9 네모.
    private static func box(around p: CGPoint, aspect: CGFloat) -> Quad {
        let w: CGFloat = 0.5, h = w * aspect * 9 / 16
        let x = min(max(p.x, w / 2), 1 - w / 2), y = min(max(p.y, h / 2), 1 - h / 2)
        return Quad(topLeft: CGPoint(x: x - w / 2, y: y - h / 2), topRight: CGPoint(x: x + w / 2, y: y - h / 2),
                    bottomRight: CGPoint(x: x + w / 2, y: y + h / 2), bottomLeft: CGPoint(x: x - w / 2, y: y + h / 2))
    }

    private func outline(_ quad: Quad, in size: CGSize) -> Path {
        let p = corners(quad).map { PreviewMapping.toView($0, aspect: detection.aspect, in: size) }
        return Path { path in
            path.addLines(p)
            path.closeSubpath()
        }
    }

    private func corners(_ q: Quad) -> [CGPoint] { [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft] }

    private static let cornerNames: [LocalizedStringKey] = ["왼쪽 위 모서리", "오른쪽 위 모서리", "오른쪽 아래 모서리", "왼쪽 아래 모서리"]

    @ViewBuilder
    private func editor(_ quad: Quad, in size: CGSize) -> some View {
        outline(quad, in: size)
            .fill(Color.green.opacity(0.15))
            .allowsHitTesting(false)
        outline(quad, in: size)
            .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            .allowsHitTesting(false)
        ForEach(0..<4, id: \.self) { i in
            let point = PreviewMapping.toView(corners(quad)[i], aspect: detection.aspect, in: size)
            Circle()
                .fill(.green)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(.white, lineWidth: 2.5))
                .frame(width: 48, height: 48)      // 손가락으로 잡기 쉬운 크기
                .contentShape(Circle())
                .position(point)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStart ?? point
                        if dragStart == nil { dragStart = point }
                        let target = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
                        guard let n = PreviewMapping.toNormalized(target, aspect: detection.aspect, in: size) else { return }
                        move(corner: i, to: CGPoint(x: min(max(n.x, 0), 1), y: min(max(n.y, 0), 1)))
                    }
                    .onEnded { _ in dragStart = nil })
                .accessibilityElement()
                .accessibilityLabel(Text(Self.cornerNames[i]))
                .accessibilityAdjustableAction { direction in
                    // VoiceOver: 위아래로 쓸면 바깥 · 안쪽으로 조금씩
                    let c = corners(quad)[i]
                    let center = CGPoint(x: corners(quad).map(\.x).reduce(0, +) / 4, y: corners(quad).map(\.y).reduce(0, +) / 4)
                    let step: CGFloat = direction == .increment ? 0.02 : -0.02
                    let d = CGPoint(x: c.x - center.x, y: c.y - center.y), m = max(hypot(d.x, d.y), 0.001)
                    move(corner: i, to: CGPoint(x: min(max(c.x + d.x / m * step, 0), 1), y: min(max(c.y + d.y / m * step, 0), 1)))
                }
        }
    }

    private func move(corner i: Int, to p: CGPoint) {
        guard var q = selected else { return }
        switch i {
        case 0: q.topLeft = p
        case 1: q.topRight = p
        case 2: q.bottomRight = p
        default: q.bottomLeft = p
        }
        selected = q
    }
}
#endif
