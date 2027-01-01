import SwiftUI
import LeeoKit
import UserNotifications

@main
struct SlideSnapApp: App {
    @StateObject private var store = Store()
    @StateObject private var feedbackPrompt = FeedbackPromptManager()
    @StateObject private var router = AppRouter.shared
    @StateObject private var cloudSync = CloudSync()
    @StateObject private var purchases = PurchaseManager.shared
    /// 구독 중인 사람에게 6개월째 · 갱신 7일 전에 한 번씩 보이는 '구독 졸업' (→ LeeoGraduation).
    @State private var showingGraduation = false
    @Environment(\.scenePhase) private var scenePhase
    /// 새 디자인(밀착 인화지)을 켜면 라이트 모드에서도 앱이 늘 검다. 기본 꺼짐 (→ ContactSheet.swift).
    @AppStorage(Contact.switchKey) private var newDesign = false

    init() {
        // 금고(예약 복원 · 업데이트 직전 백업) → 실행 카운트 → 페이월 퍼널 → 크래시 · 멈춤 진단을 한 번에 켠다.
        // 진단(MetricKit)은 이 줄 전까지 한 번도 구독된 적이 없어 허브에 기록이 0건이었다.
        // 사용 스냅샷은 발표 수 · 장표 수를 함께 담아 아래 onAppear 에서 보낸다.
        LeeoKit.bootstrap(SlideSnapSpec.self, usageReporting: false)
        // 3D 장면 셋: 팁 감사 · 등급 승급 · 베타 초대 (LeeoKit 4.8). 나머지 순간은 예전 화면 그대로다.
        LeeoStageSwitch.scenes = [.tipThanks, .gradeUp, .betaWelcome]
        // 시험 전날 복습 알림을 누르면 그 장표를 연다 (→ ExamReminder.swift).
        UNUserNotificationCenter.current().delegate = ExamReminderDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            PresentationListView()
                // 개발자가 보낸 의견에 답장하면, 앱이 앞으로 올 때 답장을 시트로 보여 준다 (LeeoKit).
                .leeoFeedbackReplyNotice(SlideSnapSpec.self)
                // 아이폰 듀오: 접힘을 재서 아래로 흘리고, 시트 · 알림창이 접힌 선을 비키게 한다.
                .foldAware()
                // 유료가 되면 콘페티, 모두에게 한 번은 감사 (LeeoKit — 판정은 LeeoStore 가 한다).
                .leeoCelebrations(appName: SlideSnapSpec.displayName)
                // 장표를 찍어 담은 뒤 즐겁게 쓰는지 한 번 묻는다 (만족 → 리뷰, 아쉬움 → 의견).
                //   근거(긍정 행동)는 촬영할 때 CameraCaptureView 가 센다.
                .leeoSatisfactionCheck(SlideSnapSpec.self)
                .preferredColorScheme(newDesign ? .dark : nil)
                #if DEBUG
                // `-reviewShot <상품 ID>` 면 앱 대신 그 상품의 심사 이미지 장면을 세운다 (→ ReviewShot.swift).
                .reviewShotScene()
                #endif
                .environmentObject(store)
                .environmentObject(feedbackPrompt)
                .environmentObject(router)
                .environmentObject(cloudSync)
                .environmentObject(purchases)
                .onOpenURL { url in
                    router.handle(url)
                }
                // App Store 이벤트 링크(<번들 ID>://paywall)로 열리면 요금제를 띄운다 (LeeoKit).
                .leeoPaywallLink { PaywallView().environmentObject(store).environmentObject(purchases) }
                .task { await refreshPlan() }
                .sheet(isPresented: $showingGraduation) {
                    LeeoGraduationOfferView(graduate: purchases.product(ProProduct.graduate)) {
                        await purchases.refresh()
                    }
                    .presentationDetents([.medium, .large])
                }
                // Spotlight 에 싣는 장표를 지금 것에 맞춘다 (→ SlideIntents.swift)
                .task { await SlideLibrary.reindex() }
                .onAppear {
                    cloudSync.attach(store)
                    if cloudSync.isEnabled { UIApplication.shared.registerForRemoteNotifications() }
                    // 마스터 모드(개발자): 새 피드백 로컬 알림이 켜져 있으면 앱을 열 때 즉시
                    // 새 피드백을 확인하고(포그라운드 보완), 다음 백그라운드 새로고침을 예약한다.
                    let feedback = LeeoFeedbackService(spec: SlideSnapSpec.self)
                    if feedback.isLocalNotifyEnabled {
                        feedback.scheduleBackgroundRefresh()
                        Task { await feedback.checkForNewFeedbackAndNotify() }
                    }
                    // 설치 스냅샷(발표 수 · 장표 수) — 하루에 한두 번. 실행 카운트는 bootstrap 이 센다.
                    UsageLog.snapshot(store)
                }
                .onChange(of: scenePhase) { _, phase in
                    // 시험 알림의 장표 수 · 지운 발표를 지금 것에 맞춘다.
                    if phase == .background { ExamReminder.refresh(store.presentations) }
                    // 앱을 다시 열 때 다른 기기에서 바뀐 내용을 가져온다.
                    if phase == .active {
                        Task {
                            await refreshPlan()
                            await cloudSync.syncNow()
                        }
                    }
                }
        }
        // 새 피드백 로컬 알림: iOS가 앱을 백그라운드에서 깨우면 새 피드백을 확인해
        // 로컬 알림을 발송하고, 다음 새로고침을 다시 예약한다(알림 켜진 경우에만).
        .backgroundTask(.appRefresh(LeeoFeedbackService.backgroundRefreshTaskIdentifier)) {
            let feedback = LeeoFeedbackService(spec: SlideSnapSpec.self)
            await feedback.checkForNewFeedbackAndNotify()
            feedback.scheduleBackgroundRefresh()
        }
    }

    /// 영수증을 다시 읽고, 때가 되면 구독 졸업을 제안한다.
    private func refreshPlan() async {
        await purchases.refresh()
        if purchases.graduationIsDue, !showingGraduation {
            purchases.markGraduationOffered()
            showingGraduation = true
        }
    }
}
