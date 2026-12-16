// 촬영은 iPhone · iPad 에서만 한다 (→ Capture.swift).
#if os(iOS) && !targetEnvironment(macCatalyst)

import SwiftUI
import AVFoundation
import LeeoKit
import SlideSnapModels

/// 카메라 프리뷰 레이어를 SwiftUI에서 사용하기 위한 래퍼
struct CameraPreview: UIViewRepresentable {

    let camera: CameraController

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = camera.session
        view.previewLayer.videoGravity = .resizeAspectFill
        camera.attachPreview(view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// 감지된 장표 모서리를 프리뷰 위에 그리는 오버레이.
/// 잘 잡히면(locked) 초록색으로 "락인"된 느낌을 줍니다.
///
/// 실제 감지는 몇 프레임에 한 번씩 뚝뚝 갱신되지만, 사용자에게는 모서리가
/// 부드럽게 따라가도록 SwiftUI가 네 모서리 좌표를 프레임 단위로 보간한다.
/// 스프링은 새 목표가 와도 움직이던 속도를 이어 가므로, 갱신 사이에 멈칫하지 않는다.
struct DetectionOverlay: View {

    let quad: Quad
    /// 감지 프레임의 가로/세로 비율 (프리뷰는 aspectFill로 채워짐)
    let aspect: CGFloat
    let locked: Bool

    var body: some View {
        let color: Color = locked ? .green : .white

        ZStack {
            // 안쪽 살짝 채우기 + 외곽선
            DetectionQuadShape(quad: quad, aspect: aspect, style: .polygon)
                .fill(color.opacity(locked ? 0.16 : 0.08))
            DetectionQuadShape(quad: quad, aspect: aspect, style: .polygon)
                .stroke(color.opacity(0.9), lineWidth: locked ? 3 : 2)

            // 네 모서리 브래킷 (락인 느낌의 코너 마커)
            DetectionQuadShape(quad: quad, aspect: aspect, style: .brackets)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.35), radius: 2)
        }
        .animation(.smooth(duration: 0.35), value: quad)
        .animation(.easeInOut(duration: 0.3), value: locked)
    }
}

/// 실시간 감지 테두리 층. 감지는 초당 여러 번 바뀌므로 촬영 화면 전체가 아니라 이 층만 다시 그려지게 떼어 둔다.
private struct DetectionLayer: View {
    @ObservedObject var detection: LiveDetection
    let autoCapture: Bool

    var body: some View {
        ZStack {
            if let quad = detection.quad {
                DetectionOverlay(quad: quad, aspect: detection.aspect, locked: detection.isLocked && !detection.isTooSmall)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: detection.quad == nil)
        .onChange(of: detection.isLocked) { _, locked in
            guard locked, !detection.isTooSmall else { return }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            // VoiceOver: 장표가 화면에 잘 잡혔음을 소리로 알린다.
            AccessibilityNotification.Announcement(autoCapture
                ? String(localized: "장표를 잘 잡았어요 · 자동으로 담는 중")
                : String(localized: "장표를 잘 잡았어요 · 지금 찍으세요")).post()
        }
    }
}

/// 세워 두기 동안 화면을 덮는 검은 판. 몇 장 담았는지만 흐리게 보이고, 누르면 카메라로 돌아온다.
/// 장표를 한동안 못 찾으면(폰이 밀렸거나 가려졌다) 한 번 울리고 알려 준다.
private struct StandOverlay: View {
    @ObservedObject var detection: LiveDetection
    let count: Int
    let onExit: () -> Void
    @State private var lost = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: lost ? "exclamationmark.triangle.fill" : "iphone")
                    .font(.title)
                Text(lost ? "장표가 안 보여요" : "세워 두는 중")
                    .font(.headline)
                Text("\(count)장")
                    .font(.subheadline.monospacedDigit())
                Text("화면을 누르면 돌아와요")
                    .font(.footnote)
            }
            .foregroundStyle(lost ? Color.orange : Color.white.opacity(0.4))
            .multilineTextAlignment(.center)
            .padding()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onExit)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task(id: detection.quad == nil) {
            guard detection.quad == nil else {
                lost = false
                return
            }
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            lost = true
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}

/// 감지 상태 안내 글 — 장표를 잡았는지 알려 준다.
private struct DetectionStatusLabel: View {
    @ObservedObject var detection: LiveDetection
    let autoCapture: Bool
    /// 자동으로 담는 중인가(자동 촬영이 켜져 있고 세워 두기가 아님). 이때만 도와 달라고 한다.
    let nudgeEnabled: Bool
    /// 사용자가 장표를 누른 횟수 — 누르면 기다리기를 처음부터 다시 센다.
    let tapCount: Int
    /// 잘 안 잡힐 때 알약을 누르면 — 장표 자리를 직접 정한다(→ ScreenPinView).
    let onPin: () -> Void
    /// 잘 안 잡혀서 '장표 자리를 정해 주세요' 를 보이는 중
    @State private var needsHelp = false
    @State private var loggedNudge = false

    /// 이만큼 잠기지 않으면 도와 달라고 한다(누른 뒤에는 노출이 맞춰질 시간을 조금 더 준다).
    private static let nudgeDelay: Duration = .seconds(3)
    private static let nudgeDelayAfterTap: Duration = .seconds(5)

    /// 흰 글씨를 얹어도 읽히는 진한 초록(기본 초록은 흰 글씨와 대비가 모자라다).
    private static let lockedGreen = Color(red: 0.11, green: 0.52, blue: 0.24)

    var body: some View {
        Group {
            if needsHelp, !detection.isLocked {
                Button(action: onPin) {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.tap.fill")
                        Text("잘 안 잡혀요 · 눌러서 장표 자리를 정해 주세요")
                            .font(.body.weight(.semibold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.yellow, in: Capsule())
                }
                .padding(.top, 4)
                .padding(.horizontal, 16)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                .accessibilityElement(children: .combine)
            } else if detection.quad != nil, detection.isTooSmall, autoCapture {
                // 너무 작게 잡혔다 — 찍어도 글자가 뭉개지니 자동으로 찍지 않고 확대를 권한다.
                HStack(spacing: 6) {
                    Image(systemName: "plus.magnifyingglass")
                    Text("장표가 너무 작아요 · 확대하거나 가까이 가 주세요")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.yellow, in: Capsule())
                .padding(.top, 4)
                .padding(.horizontal, 16)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            } else if detection.quad != nil {
                let locked = detection.isLocked
                let lockedText = autoCapture
                    ? String(localized: "장표를 잘 잡았어요 · 자동으로 담는 중")
                    : String(localized: "장표를 잘 잡았어요 · 지금 찍으세요")
                HStack(spacing: 6) {
                    Image(systemName: locked ? "checkmark.circle.fill" : "viewfinder")
                    Text(locked ? lockedText : String(localized: "장표를 화면에 맞춰 주세요"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background((locked ? Self.lockedGreen : Color.black.opacity(0.5)), in: Capsule())
                .padding(.top, 4)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.3), value: locked)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: detection.quad == nil)
        .animation(.snappy, value: needsHelp)
        .animation(.easeInOut(duration: 0.25), value: detection.isTooSmall)
        // 잠기거나, 눌렀거나, 자동 촬영을 끄면 처음부터 다시 센다.
        .task(id: "\(detection.isLocked)-\(tapCount)-\(nudgeEnabled)") {
            needsHelp = false
            guard nudgeEnabled, !detection.isLocked else { return }
            try? await Task.sleep(for: tapCount == 0 ? Self.nudgeDelay : Self.nudgeDelayAfterTap)
            guard !Task.isCancelled, !detection.isLocked else { return }
            needsHelp = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            AccessibilityNotification.Announcement(String(localized: "잘 안 잡혀요 · 눌러서 장표 자리를 정해 주세요")).post()
            if !loggedNudge {
                loggedNudge = true
                UsageLog.event("detect_nudge_shown")
            }
        }
    }
}

/// 누른 자리에 잠깐 보이는 표시(기본 카메라의 초점 네모처럼).
private struct TapMark: View {
    let point: CGPoint
    @State private var shrink = false

    var body: some View {
        Circle()
            .stroke(Color.yellow, lineWidth: 2)
            .frame(width: shrink ? 56 : 84, height: shrink ? 56 : 84)
            .position(point)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { withAnimation(.spring(duration: 0.3)) { shrink = true } }
    }
}

/// 촬영 화면 위쪽 막대의 동그란 아이콘 단추. 글자를 빼서 단추가 몇 개든, 어느 언어든 한 줄에 들어간다
/// (이름은 각 단추의 손쉬운 사용 이름으로 읽힌다).
private struct TopBarIcon: View {
    static let size: CGFloat = 44
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: Self.size, height: Self.size)
            .background(.black.opacity(0.4), in: Circle())
    }
}

/// 장표 자리를 정하는 단추. 정해 둔 동안은 핀이 초록이다.
private struct PinButton: View {
    @ObservedObject var detection: LiveDetection
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TopBarIcon(systemName: detection.isPinned ? "pin.fill" : ProFeature.pinScreen.icon("viewfinder"), tint: detection.isPinned ? .green : .white)
        }
        .accessibilityLabel("장표 자리")
        .accessibilityValue(detection.isPinned ? Text("정해 둠") : Text(""))
    }
}

/// 셔터 바깥 테두리 — 장표를 잡으면 초록, 다시 찍기면 주황.
private struct ShutterRing: View {
    @ObservedObject var detection: LiveDetection
    let retakeArmed: Bool

    var body: some View {
        Circle()
            .stroke(retakeArmed ? Color.orange : detection.isLocked && !detection.isTooSmall ? Color.green : .white, lineWidth: 4)
            .frame(width: 76, height: 76)
            .animation(.easeOut(duration: 0.15), value: detection.isLocked)
    }
}

/// 정규화(0...1, 왼쪽 위 원점) 사각형을 aspectFill 프리뷰 좌표로 그리는 애니메이터블 Shape.
/// `animatableData`로 네 모서리(8개 좌표)를 노출해 SwiftUI가 프레임 단위로 보간한다.
private struct DetectionQuadShape: Shape {
    enum Style { case polygon, brackets }

    var quad: Quad
    var aspect: CGFloat
    var style: Style

    var animatableData: AnimatablePair<
        AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>,
        AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>
    > {
        get {
            .init(
                .init(quad.topLeft.animatableData, quad.topRight.animatableData),
                .init(quad.bottomRight.animatableData, quad.bottomLeft.animatableData)
            )
        }
        set {
            quad.topLeft.animatableData = newValue.first.first
            quad.topRight.animatableData = newValue.first.second
            quad.bottomRight.animatableData = newValue.second.first
            quad.bottomLeft.animatableData = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let pts = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
            .map { map($0, in: rect.size) }
        switch style {
        case .polygon:
            return Path { path in
                path.move(to: pts[0])
                path.addLine(to: pts[1])
                path.addLine(to: pts[2])
                path.addLine(to: pts[3])
                path.closeSubpath()
            }
        case .brackets:
            return Path { path in
                for i in 0..<4 {
                    path.move(to: pointFrom(pts[i], toward: pts[(i + 1) % 4]))
                    path.addLine(to: pts[i])
                    path.addLine(to: pointFrom(pts[i], toward: pts[(i + 3) % 4]))
                }
            }
        }
    }

    private func pointFrom(_ from: CGPoint, toward to: CGPoint) -> CGPoint {
        let length: CGFloat = 26
        let dx = to.x - from.x, dy = to.y - from.y
        let m = max(hypot(dx, dy), 0.0001)
        return CGPoint(x: from.x + dx / m * length, y: from.y + dy / m * length)
    }

    private func map(_ p: CGPoint, in size: CGSize) -> CGPoint { PreviewMapping.toView(p, aspect: aspect, in: size) }
}

/// 전체 화면 촬영 화면.
/// 셔터만 계속 누르면 자동으로 감지·보정되어 발표에 차곡차곡 쌓입니다.
struct CameraCaptureView: View {

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    let presentationID: UUID
    /// 촬영이 한 장이라도 일어나면 부모에게 알린다(빈 발표 삭제 방지 + 그리드 이동 판단).
    var onCapture: (() -> Void)? = nil
    /// 새 발표로 열었지만 하루 안에 찍던 발표가 있다 — 첫 장을 찍기 전에 이어 찍기를 권한다 (→ ContinueCapture).
    var continueCandidate: Presentation? = nil
    /// 이어 찍기를 골랐다. 부모가 새 발표 초안을 버리고 그 발표로 바꾼다.
    var onContinue: ((UUID) -> Void)? = nil
    @State private var continueDismissed = false
    /// 이 장표를 다시 찍는다. 한 장을 찍으면 그 자리에 바꿔 넣고 닫는다(순서는 그대로).
    var retake: RetakeTarget? = nil
    /// 다시 찍기에서 셔터가 한 번 눌렸다(두 번 바꿔 넣지 않게).
    @State private var retakeShot = false
    /// 촬영 중 '방금 찍은 장표 다시 찍기'를 눌렀다. 다음 셔터가 그 장표를 바꾸고, 카메라는 그대로 이어 찍는다.
    @State private var armedRetake: RetakeTarget?
    /// 지금 셔터가 바꿀 장표(장표 화면에서 열었거나, 촬영 중 골랐거나).
    private var activeRetake: RetakeTarget? { retake ?? armedRetake }

    @StateObject private var camera = CameraController()
    @StateObject private var recorder = AudioRecorder()
    @ObservedObject private var purchases = PurchaseManager.shared
    /// 녹음은 Pro 기능이다. 잠겼을 때 누르면 페이월.
    @State private var paywallFeature: ProFeature?
    /// 촬영하면서 녹음할지(기억됨)
    @AppStorage("camera.recordAudio") private var recordAudio = false
    @State private var showMicDenied = false
    /// 셔터음을 끌 수 없는 나라에서, 소리가 나도 카메라 사진(고화질)으로 찍을지(기억됨).
    @AppStorage("camera.soundHQ") private var soundHQ = false
    /// 방금 무음으로 담은 장표의 글자가 작게 찍혔다 — '선명하게 다시 찍기' 를 권하는 중인 장표.
    @State private var hqOfferSlideID: UUID?
    /// 이번 촬영에서 '무음으로 계속' 을 골랐다(다시 묻지 않는다).
    @State private var hqOfferDeclined = false
    /// 이번 촬영에서 한 번 권했다(진동 · 기록은 처음 한 번만).
    @State private var hqOfferShownOnce = false
    /// 세워 두기 중인가 — 화면을 끄지 않고 어둡게 둔 채, 장표가 바뀔 때마다 알아서 담는다.
    @State private var standMode = false
    /// 세워 두기에 들어가기 전의 화면 밝기(나올 때 되돌린다).
    @State private var brightnessBeforeStand: CGFloat?
    /// 세워 두기가 녹음을 켰다(나올 때 같이 끈다). 원래 녹음하던 사람의 녹음은 건드리지 않는다.
    @State private var standStartedRecording = false
    @State private var captureCount = 0
    @State private var processingCount = 0
    @State private var lastThumbnail: UIImage?
    /// 방금 담은 영역 — 초록 선이 한 바퀴 그리고(`cutProgress` 0→1), 펴진 장표가 그 자리에서 떠오른다.
    @State private var cut: CutMark?
    /// 셔터를 눌렀고 자를 자리를 정하는 중 — 그동안 실시간 테두리를 숨긴다(두 테두리가 겹쳐 헷갈리지 않게).
    @State private var shutterPending = false
    @State private var cutProgress: CGFloat = 0
    @State private var showBlurHint = false
    /// 촬영이 어디서 막히는지 알려고 카메라를 열 때마다 이유별로 한 번만 남긴다.
    @State private var loggedBlurSkip = false
    @State private var loggedNoCorners = false

    /// 방금 담은 장표가 화면에서 썸네일 자리로 줄어들며 날아가는 연출
    @State private var flyingShot: UIImage?
    @State private var flyLanded = false
    @State private var thumbnailFrame: CGRect = .zero

    /// 가장 최근에 담은 장표(촬영 중 메모를 붙일 대상)
    @State private var lastSlideID: UUID?
    @State private var memoTargetID: UUID?
    @State private var memoDraft = ""

    /// 장표를 눌러 고른 횟수(안내 글이 기다리기를 다시 세게)와 누른 자리 표시
    @State private var screenTapCount = 0
    @State private var tapMark: CGPoint?
    @State private var previewSize: CGSize = .zero
    /// "어느 게 장표인가요?" 화면이 열려 있다.
    @State private var pinning = false

    // 줌 제스처가 시작될 때의 기준 배율
    @State private var zoomBaseline: CGFloat = 1.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.authorizationDenied {
                deniedView
            } else {
                CameraPreview(camera: camera)
                    .ignoresSafeArea()

                DetectionLayer(detection: camera.detection, autoCapture: camera.autoCaptureEnabled)
                    .opacity(shutterPending ? 0 : 1)

                // 줌 제스처를 받는 투명 레이어 (버튼들보다 아래에 두어 조작을 방해하지 않음)
                zoomGestureLayer

                if let tapMark {
                    TapMark(point: tapMark)
                        .id(screenTapCount)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }

            VStack {
                topBar
                continueBanner
                if !camera.authorizationDenied {
                    DetectionStatusLabel(detection: camera.detection, autoCapture: camera.autoCaptureEnabled,
                                         nudgeEnabled: camera.autoCaptureEnabled && !standMode && activeRetake == nil,
                                         tapCount: screenTapCount, onPin: openPin)
                }
                Spacer()
                hqOfferCard
                zoomIndicator
                standButton
                if !Self.sideControls { bottomBar }
            }
            .overlay(alignment: .trailing) {
                if Self.sideControls { sideBar }
            }

            // 감지 테두리와 같은 좌표(화면 전체)에 그린다 — 초록 선이 보던 테두리 위에 정확히 겹치게.
            GeometryReader { proxy in
                let origin = proxy.frame(in: .named(Self.space)).origin
                ZStack {
                    cutStroke
                    flyingShotView(in: proxy.size, origin: origin)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .overlay {
            if standMode {
                StandOverlay(detection: camera.detection, count: captureCount) { setStandMode(false) }
            }
        }
        .overlay {
            if pinning {
                ScreenPinView(detection: camera.detection,
                              onPin: { quad in
                                  camera.pin(quad)
                                  closePin()
                                  UINotificationFeedbackGenerator().notificationOccurred(.success)
                                  UsageLog.event("screen_pin")
                              },
                              onUnpin: { camera.unpin(); closePin() },
                              onCancel: closePin)
                    .transition(.opacity)
            }
        }
        .coordinateSpace(.named(Self.space))
        .statusBarHidden()
        .onChange(of: scenePhase) { _, phase in
            // 다른 앱으로 나가면 카메라가 멈춘다. 어두운 화면만 남아 '담는 중'으로 보이지 않게 끝낸다.
            if phase == .background { setStandMode(false) }
        }
        .onChange(of: recorder.isRecording) { _, _ in
            // 녹음이 끝나면 녹음기가 화면 꺼짐 막기를 푼다. 세워 두는 중이면 다시 막는다.
            if standMode { UIApplication.shared.isIdleTimerDisabled = true }
        }
        .paywall(for: $paywallFeature)
        .onAppear {
            camera.start()
            recorder.onFinish = { [store, presentationID] recording in
                store.addRecording(recording, to: presentationID)
            }
            // 장표 한 장만 다시 찍으러 왔을 때는 녹음하지 않는다.
            if retake == nil && recordingOn { recorder.start() }
        }
        .onChange(of: presentationID) { _, id in
            // 이어 찍기로 발표가 바뀌었다. 이미 돌고 있는 녹음도 그 발표로 간다.
            recorder.onFinish = { [store] recording in store.addRecording(recording, to: id) }
        }
        .onDisappear {
            setStandMode(false)
            camera.stop()
            recorder.stop()
        }
        .onChange(of: recorder.elapsed) { _, elapsed in
            // 장표 없이 녹음만 해도 발표로 남긴다.
            if elapsed >= 3 { onCapture?() }
        }
        .onChange(of: recorder.permissionDenied) { _, denied in
            if denied {
                recordAudio = false
                showMicDenied = true
            }
        }
        .alert("마이크 접근이 허용되지 않았습니다", isPresented: $showMicDenied) {
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("닫기", role: .cancel) {}
        } message: {
            Text("발표를 녹음하려면 설정에서 마이크 접근을 허용해 주세요.")
        }
        .alert("방금 찍은 장표에 메모", isPresented: memoAlertShown) {
            TextField("이 장표에 메모 남기기", text: $memoDraft)
            Button("저장") {
                if let memoTargetID {
                    store.setMemo(memoDraft, slideID: memoTargetID, presentationID: presentationID)
                }
            }
            Button("취소", role: .cancel) {}
        }
        .onChange(of: camera.autoCaptureTick) { _, _ in
            capture(auto: true)   // 장표가 바뀌어 초록(락인)되면 자동으로 촬영
        }
        .overlay(alignment: .top) { blurHintLabel }
    }

    /// "‘운영체제’에 이어 찍기" — 첫 장을 찍으면 사라진다. 누르면 그 발표 뒤에 붙고, ✕ 면 새 발표 그대로.
    @ViewBuilder
    private var continueBanner: some View {
        if let target = activeRetake {
            HStack(spacing: 0) {
                Label(String(localized: "장표 \(target.number) 다시 찍기"), systemImage: "arrow.triangle.2.circlepath.camera")
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 14)
                    .padding(.trailing, retake == nil ? 0 : 14)
                    .padding(.vertical, 10)
                    .accessibilityAddTraits(.isHeader)
                // 촬영 중에 고른 다시 찍기는 ✕ 로 물린다(새 장표로 이어 찍기).
                if retake == nil {
                    Button {
                        withAnimation(.snappy) { armedRetake = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 40, height: 40)
                    }
                    .accessibilityLabel(Text("다시 찍기 그만두기"))
                }
            }
            .foregroundStyle(.white)
            .background(Color.orange.opacity(0.85), in: Capsule())
            .padding(.horizontal, 24)
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if let candidate = continueCandidate, captureCount == 0, !continueDismissed {
            HStack(spacing: 0) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onContinue?(candidate.id)
                } label: {
                    Label(String(localized: "‘\(candidate.title)’에 이어 찍기"), systemImage: "arrow.uturn.forward")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .padding(.leading, 14)
                        .padding(.vertical, 10)
                }
                Button {
                    withAnimation(.snappy) { continueDismissed = true }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(Text("닫기"))
            }
            .foregroundStyle(.white)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.horizontal, 24)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// 흔들린 자동 촬영을 건너뛰었을 때 잠깐 보여주는 안내.
    @ViewBuilder
    private var blurHintLabel: some View {
        if showBlurHint {
            HStack(spacing: 6) {
                Image(systemName: "wind")
                Text("흔들린 컷은 건너뛰었어요")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.top, 60)
            .transition(.opacity)
        }
    }

    // MARK: - 줌

    /// 두 손가락 핀치 + 한 손가락 세로 스와이프로 줌을 조작하는 투명 레이어.
    /// VoiceOver 에서는 위아래로 쓸어 줌을 조절하는 하나의 요소가 된다.
    private var zoomGestureLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { previewSize = $0 }
            .gesture(pinchGesture)
            .simultaneousGesture(swipeZoomGesture)
            .simultaneousGesture(SpatialTapGesture().onEnded { selectScreen(at: $0.location) })
            .accessibilityElement()
            .accessibilityLabel("줌")
            .accessibilityValue(String(format: "%.1f×", camera.zoomFactor))
            .accessibilityAdjustableAction { direction in
                let step = max(camera.maxZoomFactor - 1, 1) / 8
                switch direction {
                case .increment: camera.setZoom(camera.zoomFactor + step)
                case .decrement: camera.setZoom(camera.zoomFactor - step)
                @unknown default: break
                }
                zoomBaseline = camera.zoomFactor
            }
    }

    /// 장표를 눌렀다 — 그 화면에 노출 · 초점을 맞추고 그 화면만 잡게 한다(→ CameraController.selectScreen).
    private func selectScreen(at location: CGPoint) {
        guard let point = detectionPoint(for: location) else { return }
        camera.selectScreen(at: point)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if screenTapCount == 0 { UsageLog.event("detect_tap") }
        screenTapCount += 1
        withAnimation(.easeOut(duration: 0.15)) { tapMark = location }
        let count = screenTapCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard screenTapCount == count else { return }
            withAnimation(.easeOut(duration: 0.3)) { tapMark = nil }
        }
    }

    /// 화면 좌표 → 감지 프레임의 정규화 좌표(프리뷰 밖이면 nil).
    private func detectionPoint(for location: CGPoint) -> CGPoint? {
        guard let point = PreviewMapping.toNormalized(location, aspect: camera.detection.aspect, in: previewSize),
              (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        return point
    }

    // MARK: - 장표 자리 정하기

    private func openPin() {
        guard purchases.allows(.pinScreen) else {
            paywallFeature = .pinScreen
            UsageLog.event("screen_pin_locked")
            return
        }
        camera.showCandidates(true)
        withAnimation(.easeOut(duration: 0.2)) { pinning = true }
        UsageLog.event("screen_pin_open")
    }

    private func closePin() {
        camera.showCandidates(false)
        withAnimation(.easeOut(duration: 0.2)) { pinning = false }
    }

    /// 두 손가락으로 벌리면 확대, 오므리면 축소
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                camera.setZoom(zoomBaseline * value.magnification)
            }
            .onEnded { _ in
                zoomBaseline = camera.zoomFactor
            }
    }

    /// 한 손가락으로 위로 스와이프하면 확대, 아래로 스와이프하면 축소
    private var swipeZoomGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                // 화면 높이의 절반을 스와이프하면 최소↔최대 줌을 오가도록 매핑
                let range = max(camera.maxZoomFactor - 1, 0.0001)
                let delta = -value.translation.height / 250 * range
                camera.setZoom(zoomBaseline + delta)
            }
            .onEnded { _ in
                zoomBaseline = camera.zoomFactor
            }
    }

    /// 현재 줌 배율 표시 (확대 중일 때만)
    @ViewBuilder
    private var zoomIndicator: some View {
        if camera.zoomFactor > 1.05 {
            Text(String(format: "%.1f×", camera.zoomFactor))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(.bottom, 12)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.15), value: camera.zoomFactor)
        }
    }

    // MARK: - 상단 바

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                (retake == nil ? Text("완료") : Text("취소"))
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.4), in: Capsule())
            }
            Spacer()
            if processingCount > 0 {
                ProgressView()
                    .tint(.white)
                    .padding(.trailing, 8)
            }
            if retake == nil { recordButton }
            if camera.photoAvailable, !camera.silentPhotoSupported { soundHQButton }
            PinButton(detection: camera.detection, action: openPin)
            Button {
                camera.autoCaptureEnabled.toggle()
            } label: {
                TopBarIcon(systemName: camera.autoCaptureEnabled ? "bolt.fill" : "bolt.slash",
                           tint: camera.autoCaptureEnabled ? .green : .white)
            }
            .accessibilityLabel("자동 촬영")
            .accessibilityValue(camera.autoCaptureEnabled ? Text("켬") : Text("끔"))
        }
        .padding()
        // 프리뷰를 가리지 않도록 촬영 단추 글씨는 너무 커지지 않게 둔다.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// 셔터음을 끌 수 없는 나라에서만 보인다 — 켜면 소리가 나는 대신 카메라 사진으로 또렷하게 찍는다.
    private var soundHQButton: some View {
        Button {
            soundHQ.toggle()
            if soundHQ { withAnimation(.snappy) { hqOfferSlideID = nil } }
        } label: {
            TopBarIcon(systemName: soundHQ ? "speaker.wave.2.fill" : "speaker.slash", tint: soundHQ ? .yellow : .white)
        }
        .accessibilityLabel("고화질 촬영 (셔터 소리 남)")
        .accessibilityValue(soundHQ ? Text("켬") : Text("끔"))
    }

    /// 무음으로 찍은 장표의 글자가 작게 찍혔을 때 — 소리가 나지만 선명하게 다시 찍을지 묻는다.
    @ViewBuilder
    private var hqOfferCard: some View {
        if hqOfferSlideID != nil, !standMode {
            VStack(alignment: .leading, spacing: 12) {
                Label("글자가 작게 찍혔어요", systemImage: "textformat.size.smaller")
                    .font(.headline)
                Text("무음 촬영은 화질이 낮아요. 셔터 소리가 나지만 선명한 사진으로 다시 찍을 수 있어요.")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    UsageLog.event("hq_offer_retake")
                    retakeInHighQuality()
                } label: {
                    Text("선명하게 다시 찍기")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.yellow)
                .foregroundStyle(.black)
                HStack {
                    Button("앞으로도 선명하게") {
                        UsageLog.event("hq_offer_always")
                        soundHQ = true
                        retakeInHighQuality()
                    }
                    Spacer()
                    Button("무음으로 계속") {
                        UsageLog.event("hq_offer_decline")
                        hqOfferDeclined = true
                        withAnimation(.snappy) { hqOfferSlideID = nil }
                    }
                }
                .font(.body.weight(.semibold))
                .tint(.white)
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: 520)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    /// 방금 권한 장표를 카메라 사진(소리 남)으로 다시 찍어 그 자리에 바꿔 넣는다.
    private func retakeInHighQuality() {
        guard let slideID = hqOfferSlideID,
              let index = store.presentation(presentationID)?.slides.firstIndex(where: { $0.id == slideID })
        else {
            withAnimation(.snappy) { hqOfferSlideID = nil }
            return
        }
        withAnimation(.snappy) {
            hqOfferSlideID = nil
            armedRetake = RetakeTarget(id: slideID, number: index + 1)
        }
        capture(forceSound: true)
    }

    /// 녹음을 켜 두었고, 지금 칸에서 쓸 수 있는가.
    private var recordingOn: Bool { recordAudio && purchases.allows(.recording) }

    /// 녹음 켜기/끄기. 녹음 중이면 빨간 점과 경과 시간을 보여 준다.
    private var recordButton: some View {
        Button(action: toggleRecording) {
            if recorder.isRecording {
                // 녹음 중에는 흐른 시간을 보인다(한 줄로).
                HStack(spacing: 5) {
                    Circle()
                        .fill(.white)
                        .frame(width: 8, height: 8)
                    Text(recorder.elapsed.clockText)
                        .font(.body.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: TopBarIcon.size)
                .background(recordBackground, in: Capsule())
            } else {
                TopBarIcon(systemName: ProFeature.recording.icon(recordingOn ? "mic.fill" : "mic.slash"), tint: recordTint)
            }
        }
        .accessibilityLabel(recorder.isRecording ? Text("녹음 중지") : Text("녹음 시작"))
        .accessibilityValue(recorder.isRecording ? recorder.elapsed.clockText : "")
    }

    /// 녹음 중이거나 꺼져 있으면 흰 글자, 켜 두고 기다리는 중이면 빨간 글자.
    private var recordTint: Color { recorder.isRecording || !recordingOn ? .white : .red }

    private var recordBackground: Color { recorder.isRecording ? .red.opacity(0.75) : .black.opacity(0.4) }

    private func toggleRecording() {
        guard purchases.allows(.recording) else {
            paywallFeature = .recording
            return
        }
        recordAudio.toggle()
        if recordAudio {
            recorder.start()
        } else {
            recorder.stop()
        }
    }

    // MARK: - 세워 두기

    /// 장표를 맞춰 놓고 누르면 화면이 어두워지고, 그 뒤로는 손대지 않아도 된다.
    @ViewBuilder
    private var standButton: some View {
        if activeRetake == nil, !camera.authorizationDenied {
            Button {
                setStandMode(true)
            } label: {
                Label("세워 두기", systemImage: ProFeature.standMode.icon("iphone"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.4), in: Capsule())
            }
            .padding(.bottom, 12)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    private func setStandMode(_ on: Bool) {
        guard on != standMode else { return }
        if on {
            guard purchases.allows(.standMode) else {
                paywallFeature = .standMode
                return
            }
            if !recorder.isRecording {
                recorder.start()
                standStartedRecording = true
            }
        } else if standStartedRecording {
            standStartedRecording = false
            if !recordingOn { recorder.stop() }
        }
        standMode = on
        camera.setStandMode(on)
        // 녹음 중이면 녹음기가 화면 꺼짐을 막고 있으니, 풀 때는 건드리지 않는다.
        if on || !recorder.isRecording { UIApplication.shared.isIdleTimerDisabled = on }
        // 화면이 검어도 LCD 는 뒤 조명이 켜져 있다. 밝기를 낮췄다가 나올 때 되돌린다.
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        if on {
            brightnessBeforeStand = screen?.brightness
            screen?.brightness = min(screen?.brightness ?? 0, 0.1)
        } else if let before = brightnessBeforeStand {
            screen?.brightness = before
            brightnessBeforeStand = nil
        }
    }

    // MARK: - 하단 바

    /// 아이패드는 양손으로 옆을 잡고 찍는다 — 아래 가운데는 손이 닿지 않으니
    /// 기본 카메라처럼 셔터를 오른쪽 가장자리 가운데(엄지 자리)에 둔다.
    private static let sideControls = UIDevice.current.userInterfaceIdiom == .pad

    private var bottomBar: some View {
        HStack {
            albumButton
            Spacer()
            shutterButton
            Spacer()
            lastSlideButtons
                .frame(width: 64)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 28)
    }

    /// 아이패드용 — 셔터가 화면 높이의 한가운데에 오도록 위아래 칸 높이를 맞춘다.
    private var sideBar: some View {
        VStack(spacing: 28) {
            albumButton
                .frame(height: Self.sideSlotHeight, alignment: .bottom)
            shutterButton
            lastSlideButtons
                .frame(height: Self.sideSlotHeight, alignment: .top)
        }
        .padding(.trailing, 28)
    }

    /// 다시 찍기 + 메모 단추 두 개가 들어가는 높이(52 + 10 + 52).
    private static let sideSlotHeight: CGFloat = 114

    private var albumButton: some View {
        Button {
            dismiss()   // 앨범 탭 → 카메라를 닫으면 촬영한 장표 그리드로 이동
        } label: {
            thumbnailView
                .frame(width: 64, height: 64)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { thumbnailFrame = $0 }
        }
        .disabled(captureCount == 0)
        .opacity(retake == nil ? 1 : 0)
        .accessibilityHidden(retake != nil)
        .accessibilityLabel("촬영한 장표 보기")
        .accessibilityValue(captureCount > 0 ? Text("\(captureCount)장") : Text(""))
    }

    private var shutterButton: some View {
        Button {
            capture()
        } label: {
            ZStack {
                ShutterRing(detection: camera.detection, retakeArmed: activeRetake != nil)
                Circle()
                    .fill(.white)
                    .frame(width: 62, height: 62)
            }
        }
        .disabled(camera.authorizationDenied || retakeShot)
        .accessibilityLabel(activeRetake == nil ? Text("촬영하기") : Text("다시 찍기"))
    }

    private var lastSlideButtons: some View {
        VStack(spacing: 10) {
            retakeLastButton
            memoButton
        }
    }

    /// 방금 담은 장표가 흔들렸거나 잘못 찍혔으면 — 다음 셔터로 그 자리를 바꾼다(순서는 그대로).
    private var retakeLastButton: some View {
        let hidden = lastSlideID == nil || retake != nil
        return Button {
            guard let lastSlideID,
                  let index = store.presentation(presentationID)?.slides.firstIndex(where: { $0.id == lastSlideID })
            else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.snappy) {
                armedRetake = armedRetake == nil ? RetakeTarget(id: lastSlideID, number: index + 1) : nil
            }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.title2)
                .foregroundStyle(armedRetake == nil ? Color.white : Color.orange)
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.4), in: Circle())
        }
        .opacity(hidden ? 0 : 1)
        .disabled(hidden || retakeShot)
        .animation(.easeOut(duration: 0.25), value: hidden)
        .accessibilityLabel("방금 찍은 장표 다시 찍기")
        .accessibilityValue(armedRetake == nil ? Text("") : Text("켬"))
    }

    /// 방금 담은 장표에 바로 메모를 붙인다(촬영을 멈추지 않고).
    private var memoButton: some View {
        Button {
            guard let lastSlideID else { return }
            memoTargetID = lastSlideID
            memoDraft = store.presentation(presentationID)?.slides.first { $0.id == lastSlideID }?.memo ?? ""
        } label: {
            Image(systemName: "note.text.badge.plus")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.4), in: Circle())
        }
        .opacity(lastSlideID == nil || retake != nil ? 0 : 1)
        .disabled(lastSlideID == nil || retake != nil)
        .animation(.easeOut(duration: 0.25), value: lastSlideID == nil)
        .accessibilityLabel("방금 찍은 장표에 메모")
    }

    private var memoAlertShown: Binding<Bool> {
        Binding(get: { memoTargetID != nil }, set: { if !$0 { memoTargetID = nil } })
    }

    private static let space = "capture"

    /// 담긴 영역. 테두리를 못 찾아 통째로 담으면 화면 전체(`Quad.full`) — 그때도 '여기까지 담았다' 를 보여 준다.
    private struct CutMark: Equatable {
        let quad: Quad
        let aspect: CGFloat
        let id = UUID()
    }

    /// 초록 선이 한 바퀴 그리는 데 걸리는 시간. 그다음에 펴진 장표가 떠오른다.
    private static let cutDuration: Double = 0.5

    /// 셔터 순간: 담길 영역의 테두리를 왼쪽 위 모서리부터 초록 선으로 한 바퀴 그린다.
    private func startCut(_ quad: Quad?) {
        guard !reduceMotion else { return }
        cutProgress = 0
        cut = CutMark(quad: quad ?? .full, aspect: camera.detection.aspect)
        withAnimation(.easeInOut(duration: Self.cutDuration)) { cutProgress = 1 }
    }

    @ViewBuilder
    private var cutStroke: some View {
        if let cut {
            DetectionQuadShape(quad: cut.quad, aspect: cut.aspect, style: .polygon)
                .trim(from: 0, to: cutProgress)
                .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .green.opacity(0.8), radius: 6)
                .transition(.opacity)
                .id(cut.id)
        }
    }

    /// 찍힌 사진에서 자를 자리(사진 좌표)와 그 자리로 편 작은 미리보기. 저장도 이 자리로 한다(다시 찾지 않는다).
    /// 정해 둔 자리면 그대로, 아니면 사진에서 다시 찾고(실시간 테두리를 힌트로) 못 찾으면 실시간 테두리.
    nonisolated private static func cutout(_ image: UIImage, liveQuad: Quad?, pinned: Bool, focal: CGFloat) async -> (Quad?, UIImage) {
        await Task.detached(priority: .userInitiated) {
            let quad = pinned ? liveQuad : ImageProcessor.detectSlideQuad(in: image, hint: liveQuad, focal: focal) ?? liveQuad
            let quick = image.downsampled(maxDimension: 600)
            guard let quad else { return (nil, quick) }
            return (quad, ImageProcessor.perspectiveCorrected(quick, quad: quad, focal: focal) ?? quick)
        }.value
    }

    /// 펴진 장표가 오려 낸 자리(초록 테두리를 감싼 네모)에서 떠올라 썸네일 자리로 줄어들며 들어간다.
    /// - Parameter origin: 이 층(화면 전체)이 촬영 화면 좌표계에서 놓인 자리 — 썸네일 자리를 이 층 좌표로 옮길 때 쓴다.
    @ViewBuilder
    private func flyingShotView(in size: CGSize, origin: CGPoint) -> some View {
        if let shot = flyingShot, shot.size.width > 0 {
            let start = Self.fitted(shot.size, in: cutBounds(in: size) ?? CGRect(origin: .zero, size: size).insetBy(dx: 24, dy: size.height * 0.15))
            let landed = thumbnailFrame.offsetBy(dx: -origin.x, dy: -origin.y)
            let rect = flyLanded ? landed : start
            Image(uiImage: shot)
                .resizable()
                .scaledToFill()
                .frame(width: rect.width, height: rect.height)
                .clipShape(RoundedRectangle(cornerRadius: flyLanded ? 10 : 6))
                .overlay(RoundedRectangle(cornerRadius: flyLanded ? 10 : 6).stroke(Color.green, lineWidth: flyLanded ? 0 : 3))
                .accessibilityHidden(true)
                .shadow(color: .black.opacity(0.4), radius: flyLanded ? 2 : 18)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    /// 초록 테두리를 감싼 네모(이 층 좌표).
    private func cutBounds(in size: CGSize) -> CGRect? {
        guard let cut else { return nil }
        let points = [cut.quad.topLeft, cut.quad.topRight, cut.quad.bottomRight, cut.quad.bottomLeft]
            .map { PreviewMapping.toView($0, aspect: cut.aspect, in: size) }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .intersection(CGRect(origin: .zero, size: size))
    }

    /// `box` 안에 `size` 비율 그대로 가장 크게 들어가는 네모(가운데).
    private static func fitted(_ size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    private func fly(_ shot: UIImage) {
        // 동작 줄이기: 날아가는 연출 없이 썸네일만 바꾼다.
        if reduceMotion {
            lastThumbnail = shot
            return
        }
        // 초록 선이 다 그려질 때까지 기다렸다가, 오려 낸 자리에서 펴진 장표를 띄운다.
        let wait = cut == nil ? 0 : Self.cutDuration + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            flyLanded = false
            flyingShot = shot
            // 시작 위치에 한 번 그린 다음 날려 보낸다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.smooth(duration: 0.5)) {
                    flyLanded = true
                    cut = nil
                    shutterPending = false
                } completion: {
                    lastThumbnail = shot
                    if flyingShot === shot { flyingShot = nil }
                }
            }
        }
    }

    private var thumbnailView: some View {
        ZStack(alignment: .topTrailing) {
            if let lastThumbnail {
                Image(uiImage: lastThumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.white.opacity(0.6), lineWidth: 1)
                    )
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.black.opacity(0.3))
                    .frame(width: 64, height: 64)
            }

            if captureCount > 0 {
                Text("\(captureCount)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
                    .offset(x: 8, y: -8)
            }
        }
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "video.slash.fill")
                .font(.largeTitle)
            Text("카메라 접근이 허용되지 않았습니다.\n설정에서 카메라 접근을 허용해 주세요.")
                .multilineTextAlignment(.center)
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .padding()
    }

    // MARK: - 촬영

    /// - Parameter auto: 자동 촬영이면 흔들린(흐릿한) 컷을 걸러내고, 결과를 카메라에 알린다.
    ///   수동 촬영은 사용자의 의도이므로 걸러내지 않고 그대로 담는다.
    /// - Parameter forceSound: 셔터음이 나도 카메라 사진으로 찍는다('선명하게 다시 찍기').
    private func capture(auto: Bool = false, forceSound: Bool = false) {
        if activeRetake != nil {
            guard !retakeShot else { return }
            retakeShot = true
        } else if hqOfferSlideID != nil {
            // 다음 장표를 찍었다 — 권하던 장표는 이미 화면에서 지나갔으니, 다시 찍으면 다른 장표가 그 자리에 들어간다.
            withAnimation(.snappy) { hqOfferSlideID = nil }
        }
        // 셔터를 누른 순간 잡혀 있던 모서리로 폅니다(화면 테두리는 늦게 따라오므로 감지값 그대로).
        let quadAtCapture = camera.latestQuad
        let pinnedAtCapture = camera.detection.isPinned
        // 렌즈의 초점 거리(확대 포함) — 올려 · 내려 찍은 장표를 실제 비율로 편다.
        let focalAtCapture = camera.focal
        // 실시간 테두리는 대충 잡은 것이라, 셔터 순간 걷어 내고 실제로 자를 자리가 정해지면 그것을 그린다.
        withAnimation(.easeOut(duration: 0.12)) { shutterPending = true }
        // 수동 촬영은 방금 담은 화면을 자동 촬영의 기준으로 삼아 같은 장표 중복을 막는다.
        if !auto { camera.markCaptured() }

        processingCount += 1
        // 녹음 속 위치를 맞추려고 처리 시각이 아닌 셔터를 누른 순간을 장표 시각으로 쓴다.
        let shotAt = Date()
        // 세워 두기는 강의 내내 혼자 찍으므로 소리 나는 사진은 쓰지 않는다.
        let allowSound = (soundHQ || forceSound) && !standMode
        var turn = 0
        turn = camera.capturePhoto(allowSound: allowSound) { image, source in
            Task { @MainActor in
                defer { if cut == nil { withAnimation(.easeOut(duration: 0.2)) { shutterPending = false } } }
                // 자동 촬영이면 흐릿한 컷은 버린다(락인 상태라 대부분 선명하지만 전환 순간을 거른다).
                if auto {
                    let blurry = await Task.detached(priority: .userInitiated) { image.isBlurry() }.value
                    if blurry {
                        if !loggedBlurSkip { loggedBlurSkip = true; UsageLog.event("auto_blur_skip") }
                        processingCount = max(0, processingCount - 1)
                        camera.finishAutoCapture(saved: false)   // 기준 유지 → 안정되면 다시 시도
                        retakeShot = false
                        flashBlurHint()
                        return
                    }
                    camera.finishAutoCapture(saved: true)
                }

                // 자를 자리를 먼저 정한다 — 화면에 그리는 테두리 · 날아가는 장표 · 저장하는 장표가 모두 같은 자리다.
                // 화면의 모서리는 프리뷰 방향이라 사진 방향으로 돌려서 쓴다.
                let (quad, quick) = await Self.cutout(image, liveQuad: quadAtCapture?.turned(clockwise: turn), pinned: pinnedAtCapture, focal: focalAtCapture)
                startCut(quad?.turned(clockwise: 360 - turn))
                fly(quick)
                if reduceMotion { shutterPending = false }

                // 다시 찍기: 그 자리에 바꿔 넣는다. 장표 화면에서 열었으면 닫고, 촬영 중이면 이어 찍는다.
                if let target = activeRetake {
                    let replaced = await store.replaceSlide(target.id, in: presentationID, with: image, detectedQuad: quad, pinned: true, focal: focalAtCapture)
                    processingCount = max(0, processingCount - 1)
                    retakeShot = false
                    guard replaced else { return }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    AccessibilityNotification.Announcement(String(localized: "새로 찍은 장표로 바꿨어요")).post()
                    if retake != nil {
                        dismiss()
                    } else {
                        withAnimation(.snappy) { armedRetake = nil }
                    }
                    return
                }

                // 즉시 피드백: 사진이 도착하자마자 카운트를 올리고 빠른 미리보기를 띄운다.
                captureCount += 1
                onCapture?()
                // VoiceOver: 화면을 볼 수 없어도 몇 장 담겼는지 알 수 있게.
                AccessibilityNotification.Announcement(String(localized: "지금까지 장표 \(captureCount)장을 담았어요")).post()
                // 촬영은 핵심 행동 — 로컬 카운트만 올린다(사용 통계 스냅샷의 eventCount에 반영).
                LeeoEngagement.shared.registerSignificantEvent()

                // 무거운 감지·보정·저장은 뒤에서 진행.
                if let added = await store.addMeasuredSlide(image: image, to: presentationID, detectedQuad: quad, createdAt: shotAt, pinned: true, focal: focalAtCapture) {
                    lastSlideID = added.id
                    offerHighQualityIfNeeded(slideID: added.id, legibility: added.legibility, source: source)
                    // 모서리를 못 찾아 펴지 못하고 통째로 담은 장표
                    if !loggedNoCorners, store.presentation(presentationID)?.slides.last(where: { $0.id == added.id })?.corners == nil {
                        loggedNoCorners = true
                        UsageLog.event("capture_no_corners")
                    }
                }
                processingCount = max(0, processingCount - 1)
            }
        }
    }

    /// 무음(동영상 화면)으로 담은 장표의 글자가 사람이 읽기 힘들 만큼 작으면, 소리가 나도 선명하게 다시 찍을지 묻는다.
    /// 셔터음을 끌 수 있는 나라에서는 처음부터 카메라 사진으로 찍으므로 묻지 않는다.
    private func offerHighQualityIfNeeded(slideID: UUID, legibility: CaptureLegibility, source: CaptureSource) {
        guard source == .videoFrame, legibility.isHardToRead,
              camera.photoAvailable, !camera.silentPhotoSupported,
              !soundHQ, !hqOfferDeclined, !standMode, hqOfferSlideID == nil, activeRetake == nil
        else { return }
        if !hqOfferShownOnce {
            hqOfferShownOnce = true
            UsageLog.event("hq_offer_shown")
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        AccessibilityNotification.Announcement(String(localized: "글자가 작게 찍혔어요")).post()
        withAnimation(.snappy) { hqOfferSlideID = slideID }
    }

    private func flashBlurHint() {
        AccessibilityNotification.Announcement(String(localized: "흔들린 컷은 건너뛰었어요")).post()
        withAnimation(.easeOut(duration: 0.2)) { showBlurHint = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(.easeOut(duration: 0.3)) { showBlurHint = false }
        }
    }
}

#endif
