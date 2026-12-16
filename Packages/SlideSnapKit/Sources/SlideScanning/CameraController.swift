// 촬영은 iPhone · iPad 에서만 한다 (→ Capture.swift).
#if os(iOS) && !targetEnvironment(macCatalyst)

import AVFoundation
import UIKit
import Vision
import CoreImage
import os
import QuartzCore

/// 실시간 감지 결과. 초당 여러 번 바뀌므로 촬영 화면 전체가 아니라
/// 테두리 · 안내 글 · 셔터 테두리처럼 이것을 그리는 작은 뷰만 다시 그려지도록 따로 둔다.
public final class LiveDetection: ObservableObject {
    /// 감지된 장표 모서리 (0...1 정규화, 왼쪽 위 원점, 프리뷰와 같은 방향)
    @Published public var quad: Quad?
    /// 감지가 여러 프레임 동안 안정적으로 유지되어 "잘 잡힌" 상태인지
    @Published public var isLocked = false
    /// 감지에 사용된 프레임의 가로/세로 비율 (프리뷰 오버레이 좌표 변환용)
    @Published public var aspect: CGFloat = 3.0 / 4.0
    /// 잡힌 장표가 화면에 비해 너무 작다 — 찍어도 글자가 뭉개지므로 자동으로 찍지 않고 확대를 권한다.
    @Published public var isTooSmall = false
    /// 사용자가 장표 자리를 정해 두었다 — 네모를 찾지 않고 그 자리를 따라간다(→ CameraController.pin).
    @Published public var isPinned = false
    /// 자리 정하기 화면에서 고를 수 있는 네모들(`CameraController.showCandidates` 가 켜져 있을 때만 채운다).
    @Published public var candidates: [Quad] = []
}

/// 찍힌 사진이 어디서 왔나.
public enum CaptureSource {
    /// 라이브 동영상 화면 한 장 — 어느 나라에서나 소리가 안 나지만, 사진보다 거칠다.
    case videoFrame
    /// 카메라 사진(AVCapturePhotoOutput) — 여러 장을 합쳐 또렷하다. 셔터음을 끌 수 없는 나라(한국 · 일본 등)에서는 소리가 난다.
    case photo
}

/// AVFoundation 캡처 세션 관리.
/// - 셔터음을 끌 수 있는 곳(iOS 18+, 지역이 허락할 때)에서는 늘 카메라 사진으로, 소리 없이 또렷하게 찍는다.
/// - 끌 수 없는 곳에서는 라이브 동영상 화면 한 장을 떠서 소리 없이 찍는다. 사용자가 '소리가 나도 선명하게' 를
///   고르면(allowSound) 그때만 카메라 사진으로 찍는다.
/// 동시에 라이브 프레임을 분석해 장표 사각형을 실시간 감지합니다.
public final class CameraController: NSObject, ObservableObject {

    public let session = AVCaptureSession()

    @Published public var authorizationDenied = false

    /// 카메라 사진(고화질)으로 찍을 수 있는가
    @Published private(set) public var photoAvailable = false
    /// 카메라 사진을 소리 없이 찍을 수 있는가 — false 면 이 나라에서는 고화질 사진에 셔터음이 난다.
    @Published private(set) public var silentPhotoSupported = false

    /// 실시간 감지 결과(화면용). 이 객체의 변화로는 촬영 화면 전체가 다시 그려지지 않는다.
    public let detection = LiveDetection()
    /// 마지막으로 감지된 모서리 그대로(화면용 보간 없이). 화면 테두리는 일부러 늦게 따라오므로 자르기엔 이 값을 쓴다.
    public private(set) var latestQuad: Quad?

    /// 현재 줌 배율 (1.0 = 확대 없음)
    @Published public var zoomFactor: CGFloat = 1.0

    /// 1배일 때 렌즈의 초점 거리(사진 긴 변 = 1). 카메라를 붙일 때 정해진다. 메인 스레드.
    private var lensFocal = Quad.defaultFocal
    /// 같은 값의 sessionQueue 사본(줌을 바꿀 때 감지 쪽에 넘긴다).
    private var sessionLensFocal = Quad.defaultFocal
    /// 감지 프레임의 초점 거리(확대 포함). videoQueue 에서만 쓴다 — 장표가 될 수 있는 모양인지 가릴 때(→ `ScreenDetector`).
    private var frameFocal = Quad.defaultFocal

    /// 지금 찍으면 사진의 초점 거리(사진 긴 변 = 1, 확대 포함) — 올려 · 내려 찍은 장표를 실제 비율로 펼 때 쓴다(→ `Quad.trueAspect`).
    /// 메인 스레드에서 읽는다.
    public var focal: CGFloat { lensFocal * zoomFactor }

    /// 렌즈가 사진 긴 변으로 보는 각도(도)로 초점 거리를 낸다.
    private static func focal(fieldOfView: Float) -> CGFloat {
        guard fieldOfView > 1, fieldOfView < 179 else { return Quad.defaultFocal }
        return 0.5 / tan(CGFloat(fieldOfView) * .pi / 360)
    }
    /// 허용되는 최대 줌 배율
    @Published public var maxZoomFactor: CGFloat = 1.0

    /// 장표가 바뀌면 자동으로 촬영할지 여부. 사용자의 선택을 앱 전역에 기억한다.
    @Published public var autoCaptureEnabled = true {
        didSet {
            autoCaptureFlag = autoCaptureEnabled
            UserDefaults.standard.set(autoCaptureEnabled, forKey: Self.autoCaptureDefaultsKey)
        }
    }
    private static let autoCaptureDefaultsKey = "camera.autoCaptureEnabled"

    /// 자동 촬영 신호. 값이 바뀌면 뷰가 촬영을 실행한다.
    @Published public var autoCaptureTick = 0

    public override init() {
        super.init()
        // 저장된 사용자 선택을 복원한다(기본값: 켜짐).
        let stored = (UserDefaults.standard.object(forKey: Self.autoCaptureDefaultsKey) as? Bool) ?? true
        autoCaptureEnabled = stored
    }

    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    /// 사진 출력이 세션에 붙었다 (sessionQueue 에서만 접근)
    private var photoReady = false
    /// 찍는 중인 사진들의 받을 곳 (sessionQueue 에서만 접근)
    private var photoHandlers: [Int64: PendingCapture] = [:]
    private let sessionQueue = DispatchQueue(label: "com.leeo.slidesnap.camera")
    // 감지가 프리뷰/촬영을 굶기지 않도록 낮은 우선순위로 둡니다.
    private let videoQueue = DispatchQueue(label: "com.leeo.slidesnap.video", qos: .utility)
    private var isConfigured = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// 기기를 돌릴 때마다 프리뷰를 다시 세우려고 코디네이터의 각도를 지켜본다.
    private var previewRotationObservation: NSKeyValueObservation?
    private var videoDevice: AVCaptureDevice?
    private var previewLayerRef: AVCaptureVideoPreviewLayer?
    /// 다음 프레임을 받아 갈 촬영 요청들 (videoQueue에서만 접근)
    private var pendingCaptures: [PendingCapture] = []
    private struct PendingCapture {
        /// 센서 방향 프레임을 사진으로 세울 회전(기기를 든 방향 반영)
        let orientation: CGImagePropertyOrientation
        let handler: (UIImage, CaptureSource) -> Void
    }
    /// 촬영 프레임을 이미지로 바꾸는 작업은 감지 큐를 막지 않도록 따로 돌립니다.
    private let stillQueue = DispatchQueue(label: "com.leeo.slidesnap.still", qos: .userInitiated)
    private let stillContext = CIContext(options: [.cacheIntermediates: false])

    // 시작 지연 진단용 (Console에서 "slidesnap"으로 필터)
    private let log = Logger(subsystem: "com.leeo.slidesnap", category: "camera")
    private var startRequestedAt: CFTimeInterval = 0
    private var didLogFirstFrame = false
    private var shutterAt: CFTimeInterval = 0

    // 라이브 감지 상태 (videoQueue에서만 접근)
    private var frameCounter = 0
    private var smoothedQuad: Quad?
    private var stableFrames = 0
    /// 연달아 장표를 놓친 감지 횟수. 잠깐 놓친 것으로는 테두리를 지우지 않는다.
    private var missedDetections = 0
    /// 감지 프레임이 센서 방향에서 시계 방향으로 돌아간 각도(초점 위치 변환용)
    private var frameRotationAngle: CGFloat = 90
    /// 감지 주기: 30fps에서 3프레임마다 = 초당 10번. 잠긴 동안은 6프레임마다로 늦춰 배터리·발열을 아낀다.
    /// 세워 두기에서는 화면이 초당 몇 장만 들어오므로 들어오는 대로 다 본다.
    private var detectionInterval: Int { standFlag ? 1 : stableFrames >= lockFrames ? 6 : 3 }
    /// 이만큼 연달아 안정되면 잠금(약 0.5초)
    private let lockFrames = 5
    /// 이만큼 연달아 놓쳐야 테두리를 지운다(약 0.3초)
    private let missTolerance = 3
    /// 사용자가 눌러 정한 장표 자리(감지 프레임 정규화 좌표). 잡힌 화면의 가운데를 따라 움직인다.
    private var anchor: CGPoint?
    /// 이만큼 연달아 못 잡으면(약 3초) 누른 자리를 잊는다 — 다른 곳을 비추면 다시 알아서 찾게.
    private let anchorLossLimit = 30
    /// 시작 직후 이 프레임 수만큼은 감지를 건너뛴다(프리뷰가 먼저 뜨도록 워밍업).
    private let warmupFrames = 20

    // 축소 감지용 재사용 자원 (videoQueue에서만 접근)
    private let detectionContext = CIContext(options: [.cacheIntermediates: false])
    private var scaledPool: CVPixelBufferPool?
    private var scaledPoolSize: CGSize = .zero

    // 자동 촬영 상태 (videoQueue에서만 접근)
    private var autoCaptureFlag = true            // autoCaptureEnabled의 스레드 안전 사본
    private var standFlag = false                 // 세워 두기 중인가 (→ setStandMode)
    private var lastAutoCaptureAt: CFTimeInterval = 0
    private let autoCaptureCooldown: CFTimeInterval = 5.0   // 최소 자동 촬영 간격(초) — 너무 빠른 연속 촬영 방지

    // 자동 촬영 중복 방지용 내용 지문 (videoQueue에서만 접근)
    private var lastCapturedSignature: [Float]?   // 직전에 담은 장표의 저해상 휘도 지문
    private var currentSignature: [Float]?        // 최근 프레임의 지문
    private var autoCapturePending = false        // 자동 촬영 신호를 내고 결과를 기다리는 중
    private let fingerprintEdge = 16              // 지문 해상도 (16×16)
    private var fingerprintPool: CVPixelBufferPool?
    /// 지문이 이 값 이상 다르면 "다른 장표"로 본다 (0~255 휘도, 평균 절대차).
    /// 작을수록 예민(작은 변화도 새 장표로), 클수록 둔감. 필요시 조정.
    private let contentChangeThreshold: Float = 12

    // 테두리 없이 찍기 (videoQueue에서만 접근)
    // 벽에 흐리게 비친 장표 · 꽉 차게 댄 화면처럼 테두리를 못 찾아도, 폰을 멈추고 글자가 있는 화면을 비추면 담는다.
    private var previousSignature: [Float]?
    /// 직전 감지와 화면이 거의 같았던 횟수(폰을 멈추고 있다)
    private var steadyTicks = 0
    /// 직전 감지와 이 값 아래로 다르면 멈춰 있다고 본다(지문 평균 절대차, 0~255).
    private let steadyThreshold: Float = 5
    /// 이만큼 멈춰 있어야(초당 10번 감지 → 약 1초) 테두리 없이 찍을지 본다.
    private let steadyTicksForTextCapture = 10

    /// 감지에 사용할 축소본의 긴 변 길이(px). 작을수록 빠르고, 정규화 좌표라 정확도 손실은 적습니다.
    private let detectionMaxEdge: CGFloat = 512

    /// 장표가 화면의 이만큼보다 작으면 자동으로 찍지 않는다(해상도가 모자라 글자가 뭉개진다 — 확대하면 된다).
    public static let minSlideShare: CGFloat = 1.0 / 6

    /// 사용자가 정해 준 장표 자리를 따라가는 중이면 있다.
    private var tracker: ScreenTracker?
    /// 다음 프레임에서 따라가기를 시작할 자리(pin 은 메인에서, 프레임은 videoQueue 에서 온다).
    private var pendingPin: Quad?
    /// 자리 정하기 화면이 열려 있다 — 프레임마다 고를 수 있는 네모를 내보낸다.
    private var candidatesFlag = false

    // MARK: - 프리뷰 연결

    /// 프리뷰 레이어를 등록한다. 화면 회전은 RotationCoordinator 의 각도를 프리뷰 연결에 넣어 맞춘다.
    public func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayerRef = layer
        rebuildRotationCoordinator()
    }

    /// 메인 스레드에서 호출. device와 previewLayer가 준비되면 코디네이터를 만든다.
    private func rebuildRotationCoordinator() {
        guard let device = videoDevice else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayerRef)
        rotationCoordinator = coordinator
        // 코디네이터는 각도를 알려 줄 뿐, 프리뷰를 돌려 주지는 않는다. 넣어 주지 않으면 프리뷰는 세로(90°)에 멈춰
        // iPad 를 가로로 들었을 때 화면이 90° 돌아가 보이고, 감지 네모 · 찍힌 사진과도 어긋난다.
        applyPreviewRotation(coordinator.videoRotationAngleForHorizonLevelPreview)
        previewRotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, change in
            guard let angle = change.newValue else { return }
            DispatchQueue.main.async { self?.applyPreviewRotation(angle) }
        }
    }

    private func applyPreviewRotation(_ angle: CGFloat) {
        guard let connection = previewLayerRef?.connection,
              connection.isVideoRotationAngleSupported(angle),
              connection.videoRotationAngle != angle else { return }
        connection.videoRotationAngle = angle
    }

    // MARK: - 시작/종료

    public func start() {
        startRequestedAt = CACurrentMediaTime()
        didLogFirstFrame = false
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.authorizationDenied = !granted
                }
                if granted {
                    self?.configureAndStart()
                }
            }
        default:
            authorizationDenied = true
        }
    }

    public func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    // 촬영 결과가 곧 비디오 프레임이므로, 가능한 가장 큰 4:3 비디오 포맷을 고릅니다.
                    Self.selectLargestFourByThreeFormat(for: device)
                    self.videoDataOutput.alwaysDiscardsLateVideoFrames = true
                    self.videoDataOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
                    if self.session.canAddOutput(self.videoDataOutput) {
                        self.session.addOutput(self.videoDataOutput)
                        // 프레임은 센서 방향 그대로 받는다. 여기서 돌리면 12MP 프레임을 초당 30번 통째로 돌려
                        // 프리뷰가 버벅이고 기기가 뜨거워진다. 돌리기는 감지용 축소본과 찍은 사진에서만 한다.
                        self.videoDataOutput.connection(with: .video)?.videoRotationAngle = 0
                    }
                    self.addPhotoOutput(for: device)
                    Self.configureFocus(for: device)
                    self.videoDevice = device
                    self.isConfigured = true
                    // 손떨림·과확대를 막기 위해 8배로 상한을 둡니다.
                    let maxZ = min(device.maxAvailableVideoZoomFactor, 8.0)
                    let currentZoom = device.videoZoomFactor
                    let lens = Self.focal(fieldOfView: device.activeFormat.videoFieldOfView)
                    self.sessionLensFocal = lens
                    self.videoQueue.async { self.frameFocal = lens * currentZoom }
                    DispatchQueue.main.async {
                        self.lensFocal = lens
                        self.rebuildRotationCoordinator()
                        self.maxZoomFactor = maxZ
                        self.zoomFactor = currentZoom
                    }
                }
                self.session.commitConfiguration()
                self.log.info("configure done +\(CACurrentMediaTime() - self.startRequestedAt, format: .fixed(precision: 2))s")
            }
            if self.isConfigured && !self.session.isRunning {
                self.session.startRunning()
                self.log.info("startRunning returned +\(CACurrentMediaTime() - self.startRequestedAt, format: .fixed(precision: 2))s")
            }
        }
    }

    /// 카메라 사진 출력을 붙인다. 사진 크기는 24MP 까지 — 48MP 는 한 장에 수십 MB 라 장표에는 지나치다.
    private func addPhotoOutput(for device: AVCaptureDevice) {
        guard session.canAddOutput(photoOutput) else { return }
        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = .quality
        let sizes = device.activeFormat.supportedMaxPhotoDimensions
        if let best = sizes.filter({ Int($0.width) * Int($0.height) <= 25_000_000 })
            .max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            photoOutput.maxPhotoDimensions = best
        }
        photoReady = true
        let silent = canSuppressShutterSound
        log.info("photo output \(self.photoOutput.maxPhotoDimensions.width)x\(self.photoOutput.maxPhotoDimensions.height) silent=\(silent)")
        DispatchQueue.main.async {
            self.photoAvailable = true
            self.silentPhotoSupported = silent
        }
    }

    /// 이 나라에서 셔터음을 끌 수 있는가(iOS 18+). 한국 · 일본 등에서는 false.
    private var canSuppressShutterSound: Bool {
        if #available(iOS 18.0, *) { return photoOutput.isShutterSoundSuppressionSupported }
        return false
    }

    // MARK: - 세워 두기

    /// 세워 두는 동안 초당 받는 화면 수. 장표는 몇 초에 한 번 바뀌므로 이 정도면 놓치지 않는다.
    private static let standFrameRate: Double = 4

    /// 세워 두기 — 폰을 세워 놓고 강의 내내 켜 두는 방식.
    /// 손에 들고 찍을 때처럼 초당 30장을 받으면 한 시간 넘게 버티지 못하므로, 센서가 내보내는 화면 수부터 줄인다.
    /// 사진 크기는 그대로라 담기는 장표의 화질은 같다. 켜져 있는 동안은 자동 촬영 설정과 상관없이 알아서 담는다.
    public func setStandMode(_ on: Bool) {
        videoQueue.async { [weak self] in self?.standFlag = on }
        sessionQueue.async { [weak self] in
            guard let device = self?.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if on {
                    let slowest = device.activeFormat.videoSupportedFrameRateRanges.map(\.minFrameRate).min() ?? 30
                    let rate = max(slowest.rounded(.up), Self.standFrameRate)
                    let duration = CMTime(value: 1, timescale: CMTimeScale(rate))
                    device.activeVideoMinFrameDuration = duration
                    device.activeVideoMaxFrameDuration = duration
                } else {
                    // .invalid 는 '이 포맷의 기본값으로' 라는 뜻이다.
                    device.activeVideoMinFrameDuration = .invalid
                    device.activeVideoMaxFrameDuration = .invalid
                }
                device.unlockForConfiguration()
            } catch {
                return
            }
        }
    }

    // MARK: - 촬영

    /// 한 장 찍는다.
    /// - 셔터음을 끌 수 있으면 늘 카메라 사진으로(소리 없이, 또렷하게).
    /// - 끌 수 없으면 allowSound 일 때만 카메라 사진(소리 남), 아니면 다음 라이브 화면 한 장(무음).
    /// - Parameter handler: 메인 스레드에서 불린다. 두 번째 값은 어디서 찍혔는지.
    /// - Returns: 찍힌 사진이 감지 화면(프리뷰 방향)보다 시계 방향으로 몇 도 돌아 있는지(0 · 90 · 180 · 270).
    ///   화면이 세로로 잠긴 채 폰을 옆으로 들면 사진은 가로로 선다 — 화면의 모서리를 사진에 쓰려면 이만큼 돌린다.
    @discardableResult
    public func capturePhoto(allowSound: Bool = false, _ handler: @escaping (UIImage, CaptureSource) -> Void) -> Int {
        // 프레임은 센서 방향으로 오므로, 기기를 든 방향만큼 돌려 세운다.
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        let previewAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview ?? 90
        let turn = ((Int((angle - previewAngle).rounded()) % 360) + 360) % 360
        let request = PendingCapture(orientation: Self.orientation(forClockwiseDegrees: angle), handler: handler)
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else { return }
            self.shutterAt = CACurrentMediaTime()
            let silent = self.canSuppressShutterSound
            if self.photoReady, silent || allowSound {
                self.capturePhotoOutput(request, angle: angle, silent: silent)
            } else {
                self.captureVideoFrame(request)
            }
        }
        return turn
    }

    /// 다음 라이브 화면 한 장을 그대로 사진으로 쓴다(무음).
    private func captureVideoFrame(_ request: PendingCapture) {
        videoQueue.async { [weak self] in self?.pendingCaptures.append(request) }
    }

    /// 카메라 사진으로 찍는다. sessionQueue 에서 부른다.
    private func capturePhotoOutput(_ request: PendingCapture, angle: CGFloat, silent: Bool) {
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        settings.photoQualityPrioritization = .quality
        if #available(iOS 18.0, *), silent {
            settings.isShutterSoundSuppressionEnabled = true
        }
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        photoHandlers[settings.uniqueID] = request
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    /// 시계 방향 회전 각도(도)를 이미지 방향으로 바꿉니다.
    private static func orientation(forClockwiseDegrees degrees: CGFloat) -> CGImagePropertyOrientation {
        let normalized = (Int(degrees.rounded()) % 360 + 360) % 360
        switch normalized {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    /// 30fps 이상을 지원하는 4:3 포맷 중 해상도가 가장 큰 것을 활성화합니다.
    /// 실패하면 .photo 프리셋의 기본 포맷을 그대로 씁니다.
    private static func selectLargestFourByThreeFormat(for device: AVCaptureDevice) {
        let candidates = device.formats.filter { format in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let supports30 = format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
            return Int(d.width) * 3 == Int(d.height) * 4 && supports30
        }
        guard let best = candidates.max(by: { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return Int(da.width) * Int(da.height) < Int(db.width) * Int(db.height)
        }) else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = best
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    // MARK: - 초점

    /// 연속 자동 초점·노출을 켜고, 초점이 오갈 때 울렁이지 않게 천천히 맞추도록 한다.
    private static func configureFocus(for device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = true }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    /// 잡은 장표의 가운데로 초점과 노출을 옮긴다. 어두운 강의실에서도 화면 밝기에 맞춰진다.
    /// - Parameter point: 감지 프레임 기준 정규화 좌표(왼쪽 위 원점)
    private func focus(at point: CGPoint) {
        // 감지 프레임은 센서에서 시계 방향으로 돌아가 있으므로, 거꾸로 돌려 센서 좌표로 바꾼다.
        let devicePoint: CGPoint
        switch (Int(frameRotationAngle.rounded()) % 360 + 360) % 360 {
        case 90: devicePoint = CGPoint(x: point.y, y: 1 - point.x)
        case 180: devicePoint = CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 270: devicePoint = CGPoint(x: 1 - point.y, y: point.x)
        default: devicePoint = point
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                return
            }
        }
    }

    // MARK: - 줌

    /// 줌 배율을 설정합니다. 기기가 허용하는 범위(및 8배 상한)로 자동 보정됩니다.
    /// 제스처 이벤트 사이를 메우도록 목표 배율까지 빠르게 미끄러지듯 따라간다.
    public func setZoom(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            let upperBound = min(device.maxAvailableVideoZoomFactor, 8.0)
            let clamped = max(device.minAvailableVideoZoomFactor, min(factor, upperBound))
            do {
                try device.lockForConfiguration()
                device.ramp(toVideoZoomFactor: clamped, withRate: 16)
                device.unlockForConfiguration()
            } catch {
                return
            }
            let focal = self.sessionLensFocal * clamped
            self.videoQueue.async { self.frameFocal = focal }
            DispatchQueue.main.async { self.zoomFactor = clamped }
        }
    }
}

// MARK: - 카메라 사진

extension CameraController: AVCapturePhotoCaptureDelegate {

    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        sessionQueue.async { [weak self] in
            guard let self, let request = self.photoHandlers.removeValue(forKey: id) else { return }
            // 사진 데이터에 든 방향(EXIF)을 UIImage 가 읽어 세운다.
            if let data, let image = UIImage(data: data) {
                self.log.info("photo ready +\(CACurrentMediaTime() - self.shutterAt, format: .fixed(precision: 2))s (camera photo)")
                DispatchQueue.main.async { request.handler(image, .photo) }
            } else {
                // 사진이 실패하면 라이브 화면 한 장으로라도 담는다(셔터를 눌렀는데 아무것도 안 남지 않게).
                self.log.error("photo failed: \(String(describing: error))")
                self.captureVideoFrame(request)
            }
        }
    }
}

// MARK: - 라이브 프레임 감지

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {

    public func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if !didLogFirstFrame {
            didLogFirstFrame = true
            log.info("first video frame +\(CACurrentMediaTime() - self.startRequestedAt, format: .fixed(precision: 2))s")
        }
        // 감지 축소본은 프리뷰와 같은 방향으로 세운다(오버레이 좌표가 맞도록). 프레임 자체는 돌리지 않는다.
        frameRotationAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview ?? 90

        // 촬영 요청이 있으면 이 프레임을 사진으로 넘깁니다.
        if !pendingCaptures.isEmpty, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let requests = pendingCaptures
            pendingCaptures.removeAll()
            deliverStill(pixelBuffer, to: requests)
        }

        // 30fps를 다 처리하면 무거우므로 몇 프레임에 한 번만 감지합니다.
        // 시작 직후 몇 프레임은 건너뛰어 프리뷰가 먼저 부드럽게 뜨도록 합니다.
        frameCounter += 1
        guard frameCounter > warmupFrames, frameCounter % detectionInterval == 0 else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        detectRectangle(in: pixelBuffer)
    }

    /// 프레임을 바로 선 CGImage로 떠서 촬영 요청들에 전달합니다. 무거운 변환은 stillQueue에서 처리합니다.
    /// 회전은 GPU 가 그리면서 함께 하므로, 뒤에서 12MP 사진을 CPU 로 다시 돌려 그릴 일이 없다.
    private func deliverStill(_ pixelBuffer: CVPixelBuffer, to requests: [PendingCapture]) {
        stillQueue.async { [weak self] in
            guard let self else { return }
            for request in requests {
                let upright = CIImage(cvPixelBuffer: pixelBuffer).oriented(request.orientation)
                guard let cgImage = self.stillContext.createCGImage(upright, from: upright.extent) else { continue }
                let image = UIImage(cgImage: cgImage)
                DispatchQueue.main.async { request.handler(image, .videoFrame) }
            }
            self.log.info("photo ready +\(CACurrentMediaTime() - self.shutterAt, format: .fixed(precision: 2))s")
        }
    }

    /// 프레임을 프리뷰 방향으로 세우면서 긴 변 detectionMaxEdge 이하로 줄여 재사용 풀 버퍼에 그립니다.
    /// 회전은 이 작은 그림에서만 하므로 거의 공짜다.
    private func downscaledBuffer(from pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let source = CIImage(cvPixelBuffer: pixelBuffer).oriented(Self.orientation(forClockwiseDegrees: frameRotationAngle))
        let w = source.extent.width, h = source.extent.height
        let longEdge = max(w, h)
        guard longEdge > 0 else { return nil }

        let scale = min(1, detectionMaxEdge / longEdge)
        let dw = Int((w * scale).rounded()), dh = Int((h * scale).rounded())

        if scaledPool == nil || Int(scaledPoolSize.width) != dw || Int(scaledPoolSize.height) != dh {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: dw,
                kCVPixelBufferHeightKey as String: dh,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
            scaledPool = pool
            scaledPoolSize = CGSize(width: dw, height: dh)
        }

        guard let pool = scaledPool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let outBuffer = out else { return nil }

        let scaled = source
            .transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        detectionContext.render(scaled, to: outBuffer)
        return outBuffer
    }

    private func detectRectangle(in pixelBuffer: CVPixelBuffer) {
        // 12MP 원본에 바로 감지를 돌리면 무거우므로 긴 변을 512px로 줄이고 프리뷰 방향으로 세워서 감지합니다.
        // 재사용 컨텍스트/버퍼로 렌더링해 매 프레임 리소스를 새로 만들지 않습니다.
        // 정규화 좌표(0...1)는 축소해도 그대로라 오버레이/보정에 영향이 없습니다.
        guard let target = downscaledBuffer(from: pixelBuffer) else { return }
        let width = CGFloat(CVPixelBufferGetWidth(target))
        let height = CGFloat(CVPixelBufferGetHeight(target))
        let aspect = height > 0 ? width / height : 0.75

        // 자동 촬영 중복 방지를 위해 현재 화면의 내용 지문을 갱신한다.
        currentSignature = makeSignature(from: target)
        if let previous = previousSignature, let current = currentSignature,
           Self.signatureDistance(previous, current) < steadyThreshold {
            steadyTicks += 1
        } else {
            steadyTicks = 0
        }
        previousSignature = currentSignature

        let frame = CIImage(cvPixelBuffer: target)
        if candidatesFlag { publishCandidates(in: frame) }

        // 사용자가 정해 준 자리가 있으면 찾지 않고 따라간다. 움직임을 못 잰 프레임은 자리를 그대로 둔다.
        if let pin = pendingPin {
            pendingPin = nil
            tracker = ScreenTracker(frame: frame, quad: pin)
            smoothedQuad = pin
            stableFrames = lockFrames    // 사람이 정한 자리는 곧바로 잡힌 것으로 본다
        }
        if let tracker, !tracker.fits(frame) {
            // 폰을 돌렸다 — 정한 자리가 더는 맞지 않으니 풀고 다시 찾는다.
            self.tracker = nil
            DispatchQueue.main.async { self.detection.isPinned = false }
        }
        if let tracker {
            tracker.track(frame)
            publish(tracker.quad, aspect: aspect)
            return
        }

        // 가장 큰 네모가 아니라 '장표 화면'을 고른다(수납장 · 벽 칸을 잡지 않게, → ScreenDetector).
        // 직전에 잡은 네모를 넘겨 같은 화면을 이어 잡게 한다 — 테두리가 번갈아 뛰면 잠기지 않아 자동 촬영이 안 된다.
        let quad = ScreenDetector.detect(in: frame, previous: smoothedQuad, anchor: anchor, focal: frameFocal)
        publish(quad, aspect: aspect)
        if quad == nil { considerTextCapture(in: frame) }
    }

    /// 테두리를 못 찾았어도 사용자가 장표를 비추고 있으면 담는다 — 폰을 약 1초 멈췄고, 장표만 한 글자 묶음이 보일 때.
    /// 글자 감지는 무거워서 멈춰 있는 동안에도 다섯 번에 한 번만 본다. 자르기는 찍은 사진에서 다시 찾는다(→ SlideFactory).
    private func considerTextCapture(in frame: CIImage) {
        guard autoCaptureFlag || standFlag, !autoCapturePending, anchor == nil,
              steadyTicks >= steadyTicksForTextCapture, steadyTicks % 5 == 0,
              // 글자 묶음은 장표보다 조금 작다 — 장표가 화면 1/6 이면 글자는 그 6할쯤.
              ScreenDetector.slideText(in: frame, minArea: Self.minSlideShare * 0.6) != nil else { return }
        maybeAutoCapture()
    }

    /// 지터를 줄이도록 부드럽게 이어 붙이고, 여러 프레임 안정되면 잠금(lock) 상태로 표시합니다.
    /// - 한두 번 놓친 감지로는 테두리를 지우지 않는다(깜빡임 방지).
    /// - 한 번 잠기면 조금 더 큰 흔들림까지 봐준다(잠금이 켜졌다 꺼졌다 하지 않게).
    /// 잠금이 유지되는 동안 매 감지 주기에 자동 촬영 여부를 판단합니다(실제 촬영은
    /// 내용이 직전에 담은 장표와 충분히 다를 때만 — `maybeAutoCapture` 참고).
    private func publish(_ quad: Quad?, aspect: CGFloat) {
        guard let quad else {
            missedDetections += 1
            if missedDetections >= anchorLossLimit { anchor = nil }
            guard missedDetections >= missTolerance, smoothedQuad != nil else { return }
            smoothedQuad = nil
            stableFrames = 0
            DispatchQueue.main.async {
                self.latestQuad = nil
                self.detection.quad = nil
                if self.detection.isLocked { self.detection.isLocked = false }
                if self.detection.isTooSmall { self.detection.isTooSmall = false }
            }
            return
        }
        missedDetections = 0
        // 누른 자리는 잡힌 화면을 따라간다(폰을 조금 움직여도 같은 화면).
        if anchor != nil { anchor = Self.center(of: quad) }

        let wasLocked = stableFrames >= lockFrames
        let smoothed: Quad
        if let prev = smoothedQuad {
            smoothed = Self.lerp(prev, quad, 0.45)
            let tolerance: CGFloat = wasLocked ? 0.08 : 0.045
            stableFrames = Self.maxCornerDelta(prev, quad) < tolerance ? stableFrames + 1 : 0
        } else {
            smoothed = quad
            stableFrames = 0
        }
        smoothedQuad = smoothed
        let locked = stableFrames >= lockFrames
        let tooSmall = ScreenDetector.area(smoothed) < Self.minSlideShare
        if locked, !wasLocked {
            focus(at: Self.center(of: smoothed))
        }

        DispatchQueue.main.async {
            self.latestQuad = quad
            let detection = self.detection
            // 같은 값을 다시 넣어도 다시 그리게 되므로 바뀐 것만 넣는다.
            if detection.aspect != aspect { detection.aspect = aspect }
            detection.quad = smoothed
            if detection.isLocked != locked { detection.isLocked = locked }
            if detection.isTooSmall != tooSmall { detection.isTooSmall = tooSmall }
        }

        if locked, !tooSmall {
            maybeAutoCapture()
        }
    }

    /// 잠금 상태에서, 직전에 담은 장표와 내용이 충분히 다를 때만 자동 촬영 신호를 낸다.
    /// - 같은 장표를 계속 비춰도 지문이 비슷하므로 재촬영하지 않는다(스팸 방지).
    /// - 화면(프레임)은 고정이고 장표 내용만 바뀌는 상황에서도 지문 차이로 새로 담는다.
    /// - 쿨다운은 전환 순간의 흐릿한 중간 프레임이 중복 촬영되는 것만 막는다.
    private func maybeAutoCapture() {
        // 직전 신호의 결과(저장/버림)를 기다리는 동안은 새로 내지 않는다.
        guard autoCaptureFlag || standFlag, !autoCapturePending else { return }
        let now = CACurrentMediaTime()
        guard now - lastAutoCaptureAt > autoCaptureCooldown else { return }

        // 첫 장표(기준 지문 없음)는 바로 담고, 이후엔 내용이 바뀌었을 때만 담는다.
        if let last = lastCapturedSignature, let current = currentSignature {
            guard Self.signatureDistance(last, current) > contentChangeThreshold else { return }
        }

        // 기준 지문은 여기서 올리지 않는다. 흐릿해서 버려질 수 있으므로,
        // 실제로 저장에 성공했을 때(finishAutoCapture(saved:true))만 갱신한다.
        autoCapturePending = true
        lastAutoCaptureAt = now
        DispatchQueue.main.async { self.autoCaptureTick &+= 1 }
    }

    /// 사용자가 프리뷰에서 장표를 눌렀다 — 그 화면에 노출 · 초점을 맞추고, 그 점을 담은 화면만 잡는다.
    /// 노출이 밝은 화면에 맞으면 주변이 어두워져 화면 테두리가 또렷해지므로 감지도 쉬워진다.
    /// - Parameter point: 감지 프레임 기준 정규화 좌표(왼쪽 위 원점) — 테두리 오버레이와 같은 좌표계
    public func selectScreen(at point: CGPoint) {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.anchor = point
            self.missedDetections = 0
            // 다른 네모에 잠겨 있었으면 풀고 새로 고른다.
            if let current = self.smoothedQuad, !ScreenDetector.contains(current, point) {
                self.smoothedQuad = nil
                self.stableFrames = 0
                DispatchQueue.main.async {
                    self.latestQuad = nil
                    self.detection.quad = nil
                    if self.detection.isLocked { self.detection.isLocked = false }
                }
            }
            self.focus(at: point)
        }
    }

    // MARK: - 장표 자리 정해 두기

    /// 자리 정하기 화면을 열고 닫는다. 열려 있는 동안 고를 수 있는 네모들을 `detection.candidates` 로 내보낸다.
    public func showCandidates(_ on: Bool) {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.candidatesFlag = on
            if !on { DispatchQueue.main.async { self.detection.candidates = [] } }
        }
    }

    /// 사용자가 고르거나 그린 장표 자리를 정해 둔다. 그 뒤로는 네모를 찾지 않고 이 자리를 화면 움직임만큼 옮겨 간다.
    /// - Parameter quad: 감지 프레임 기준 정규화 좌표(왼쪽 위 원점) — 테두리 오버레이와 같은 좌표계
    public func pin(_ quad: Quad) {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.pendingPin = quad
            self.anchor = nil
            self.missedDetections = 0
            DispatchQueue.main.async { self.detection.isPinned = true }
            self.focus(at: Self.center(of: quad))
        }
    }

    /// 정해 둔 자리를 풀고 다시 스스로 찾는다.
    public func unpin() {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.tracker = nil
            self.pendingPin = nil
            self.stableFrames = 0
            DispatchQueue.main.async { self.detection.isPinned = false }
        }
    }

    /// 고를 수 있는 네모: Vision 이 본 네모들과 지금 잡힌 테두리. 거의 같은 것은 하나만, 너무 작은 것은 뺀다.
    private func publishCandidates(in frame: CIImage) {
        var found: [Quad] = []
        for q in [smoothedQuad].compactMap({ $0 }) + ScreenDetector.rectangles(in: frame)
        where ScreenDetector.area(q) > 0.02
            && ScreenDetector.isSlideShape(q, aspect: frame.extent.width / max(frame.extent.height, 1), focal: frameFocal)
            && !found.contains(where: { ScreenDetector.maxCornerDelta($0, q) < 0.03 }) {
            found.append(q)
        }
        DispatchQueue.main.async { self.detection.candidates = found }
    }

    /// 자동 촬영 결과를 반영한다.
    /// - saved=true: 이 화면을 기준 지문으로 삼아 같은 장표를 다시 담지 않는다.
    /// - saved=false(흔들림 등으로 버림): 기준을 그대로 두어, 안정되면 다시 담게 한다.
    public func finishAutoCapture(saved: Bool) {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.autoCapturePending = false
            if saved, let current = self.currentSignature {
                self.lastCapturedSignature = current
            }
            self.lastAutoCaptureAt = CACurrentMediaTime()
        }
    }

    /// 수동 촬영 등 외부에서 한 장 담았을 때, 그 화면을 기준 지문으로 삼는다.
    /// (직후 자동 촬영이 같은 장표를 중복으로 담지 않도록)
    public func markCaptured() {
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.lastAutoCaptureAt = CACurrentMediaTime()
            if let current = self.currentSignature { self.lastCapturedSignature = current }
        }
    }

    /// 프레임에서 16×16 저해상 휘도 지문을 만든다. 전역 밝기 변화(자동 노출)에 둔감하도록
    /// 평균을 빼서 반환한다. 값이 클수록 밝은 픽셀.
    private func makeSignature(from buffer: CVPixelBuffer) -> [Float]? {
        let edge = fingerprintEdge
        if fingerprintPool == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: edge,
                kCVPixelBufferHeightKey as String: edge,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
            fingerprintPool = pool
        }
        guard let pool = fingerprintPool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let outBuffer = out else { return nil }

        let w = CGFloat(CVPixelBufferGetWidth(buffer))
        let h = CGFloat(CVPixelBufferGetHeight(buffer))
        guard w > 0, h > 0 else { return nil }
        let scaled = CIImage(cvPixelBuffer: buffer)
            .transformed(by: CGAffineTransform(scaleX: CGFloat(edge) / w, y: CGFloat(edge) / h))
        detectionContext.render(scaled, to: outBuffer)

        CVPixelBufferLockBaseAddress(outBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(outBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(outBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(outBuffer)
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        var lumas = [Float](repeating: 0, count: edge * edge)
        var sum: Float = 0
        for y in 0..<edge {
            let row = ptr + y * bytesPerRow
            for x in 0..<edge {
                let px = row + x * 4          // BGRA
                let l = 0.114 * Float(px[0]) + 0.587 * Float(px[1]) + 0.299 * Float(px[2])
                lumas[y * edge + x] = l
                sum += l
            }
        }
        let mean = sum / Float(edge * edge)
        for i in lumas.indices { lumas[i] -= mean }
        return lumas
    }

    /// 두 지문의 평균 절대차(0~255 휘도 기준). 클수록 다른 화면.
    private static func signatureDistance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .greatestFiniteMagnitude }
        var s: Float = 0
        for i in a.indices { s += abs(a[i] - b[i]) }
        return s / Float(a.count)
    }

    // MARK: - Quad 보조 계산

    private static func lerp(_ a: Quad, _ b: Quad, _ t: CGFloat) -> Quad {
        func mix(_ p: CGPoint, _ q: CGPoint) -> CGPoint {
            CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
        }
        return Quad(
            topLeft: mix(a.topLeft, b.topLeft),
            topRight: mix(a.topRight, b.topRight),
            bottomRight: mix(a.bottomRight, b.bottomRight),
            bottomLeft: mix(a.bottomLeft, b.bottomLeft)
        )
    }

    private static func center(of q: Quad) -> CGPoint {
        CGPoint(x: (q.topLeft.x + q.topRight.x + q.bottomRight.x + q.bottomLeft.x) / 4,
                y: (q.topLeft.y + q.topRight.y + q.bottomRight.y + q.bottomLeft.y) / 4)
    }

    private static func maxCornerDelta(_ a: Quad, _ b: Quad) -> CGFloat {
        func dist(_ p: CGPoint, _ q: CGPoint) -> CGFloat { hypot(p.x - q.x, p.y - q.y) }
        return max(
            dist(a.topLeft, b.topLeft),
            dist(a.topRight, b.topRight),
            dist(a.bottomRight, b.bottomRight),
            dist(a.bottomLeft, b.bottomLeft)
        )
    }
}

#endif
