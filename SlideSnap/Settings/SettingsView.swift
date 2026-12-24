//
//  SettingsView.swift
//  SlideSnap
//
//  설정 — 요금제와 응원 · 촬영 · 발표 동기화 · 데이터와 도움말 · 의견 보내기 (클립키보드와 같은 차례).
//  피드백 회신용 이름 · 이메일은 피드백 화면이 직접 받고 기억한다(LeeoKit).
//

import SwiftUI
import EventKit
import LeeoKit

struct SettingsView: View {
    @EnvironmentObject private var cloudSync: CloudSync
    @ObservedObject private var purchases = PurchaseManager.shared
    @State private var paywallFeature: ProFeature?
    @State private var showingManageSubscription = false
    /// 구독 중인 사람이 평생으로 옮겨 가는 시트 (→ LeeoGraduation).
    @State private var showingGraduation = false
    /// 구매 복원을 눌렀는데 찾지 못했을 때 그 까닭.
    @State private var restoreMessage: String?
    @State private var enablingSync = false
    @State private var showingFeedback = false
    @AppStorage(LaunchCamera.key) private var launchCamera: LaunchCamera = .always
    @AppStorage(CalendarNaming.key) private var calendarNaming = false
    @AppStorage(CalendarNaming.calendarsKey) private var chosenCalendars = ""
    @State private var showCalendarDenied = false
    @Environment(\.dismiss) private var dismiss

    /// 마스터(개발자) 모드 — 버전 행 7번 탭으로 토글. 피드백 수신함 진입점 노출.
    @AppStorage("dev.masterMode") private var masterModeEnabled = false
    @State private var versionTapCount = 0
    @State private var showMasterModeAlert = false

    var body: some View {
        NavigationStack {
            Form {
                planSection

                if Capture.isAvailable { captureSection }

                Section {
                    Toggle(isOn: syncBinding) {
                        Label("iCloud 동기화", systemImage: "arrow.triangle.2.circlepath.icloud")
                    }
                    .disabled(enablingSync)
                    if cloudSync.isEnabled {
                        Button {
                            Task { await cloudSync.syncNow() }
                        } label: {
                            HStack {
                                Text("지금 동기화")
                                Spacer()
                                if cloudSync.isSyncing || enablingSync { ProgressView() }
                            }
                        }
                        .disabled(cloudSync.isSyncing)
                    }
                } header: {
                    Text("발표 동기화")
                } footer: {
                    syncFooter
                }

                Section("데이터와 도움말") {
                    // 내가 만든 것은 이 기기와 내 iCloud 에만 — 개발자의 부탁 스위치도 여기 (LeeoKit).
                    LeeoDataPromiseLink<SlideSnapSpec>()
                    NavigationLink { LeeoVaultView(appName: SlideSnapSpec.displayName) } label: {
                        Label(LeeoVaultText.entry, systemImage: "externaldrive.badge.timemachine")
                    }
                    LeeoShareAppLink<SlideSnapSpec>()
                }

                // 사용자가 보는 설정의 맨 끝. 버전은 이 칸 아래에 늘 보인다(클립키보드와 같다).
                feedbackSection

                if masterModeEnabled {
                    Section("개발자") {
                        NavigationLink {
                            FeedbackInboxView()
                        } label: {
                            Label("접수된 피드백", systemImage: "tray.full")
                        }
                        NavigationLink {
                            LeeoUsageStatsView<SlideSnapSpec>()
                        } label: {
                            Label("사용 통계", systemImage: "chart.bar.xaxis")
                        }
                    }
                }
            }
            .navigationTitle("설정")
            .paywall(for: $paywallFeature)
            .sheet(isPresented: $showingFeedback) { FeedbackView() }
            .manageSubscriptionsSheet(isPresented: $showingManageSubscription)
            .sheet(isPresented: $showingGraduation) {
                LeeoGraduationOfferView(graduate: purchases.product(ProProduct.graduate)) {
                    await purchases.refresh()
                }
                .presentationDetents([.medium, .large])
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                }
            }
            .alert(
                masterModeEnabled ? String(localized: "개발자 모드가 켜졌어요") : String(localized: "개발자 모드가 꺼졌어요"),
                isPresented: $showMasterModeAlert
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                if masterModeEnabled {
                    Text("아래에 '접수된 피드백' 메뉴가 나타납니다.")
                }
            }
        }
    }

    private var syncBinding: Binding<Bool> {
        Binding(
            get: { cloudSync.isEnabled },
            set: { on in
                if on {
                    enablingSync = true
                    Task {
                        await cloudSync.enable()
                        if cloudSync.isEnabled { UIApplication.shared.registerForRemoteNotifications() }
                        enablingSync = false
                    }
                } else {
                    cloudSync.disable()
                }
            }
        )
    }

    /// 요금제와 응원 — 돈 이야기는 여기 한 칸에 모은다(두번알림 · 클립키보드와 같다).
    /// 요금제 → (구독 관리 · 평생으로 바꾸기) → 내 회원 카드 → 응원 → 선물하기 → 구매 복원.
    private var planSection: some View {
        Section {
            // 산 사람은 여기서 내 회원 카드로 들어간다. Pro 면 이 줄 하나로 끝난다.
            LeeoMemberCardRow<SlideSnapSpec>(purchases.tier.plan) { PaywallView() }
            if purchases.tier < .pro {
                // 설정의 다른 줄처럼 화면으로 넘어간다.
                NavigationLink {
                    PaywallView(embedded: true)
                } label: {
                    LabeledContent {
                        if purchases.isKnown {
                            // Plus 평생인 사람은 Pro 를 차액만 내고 얻는다 — Pro 기능을 누르지 않아도 여기서 보이게 한다.
                            if purchases.tier == .plus, purchases.ownsPlusLifetime,
                               let upgrade = purchases.product(ProProduct.id(.pro, .lifetime, ownsPlusLifetime: true)) {
                                Text(verbatim: "Plus · Pro +\(upgrade.displayPrice)")
                            } else {
                                Text(purchases.tier.title)
                            }
                        }
                    } label: {
                        Label("장표스냅 Plus · Pro", systemImage: "sparkles")
                    }
                }
            }
            if purchases.subscription != nil {
                Button { showingManageSubscription = true } label: {
                    Label(LeeoLadderText.manageSubscription, systemImage: "calendar.badge.clock")
                }
                // 구독 중인 사람이 언제든 평생으로 옮겨 갈 수 있는 길. 졸업가 상품을 못 불러왔으면 세우지 않는다.
                if purchases.product(ProProduct.graduate) != nil {
                    Button { showingGraduation = true } label: {
                        Label(LeeoLadderText.switchToLifetimeEntry, systemImage: "infinity")
                    }
                }
            }
            // 응원 — 낸 사람에게는 후원 단계 배지(LeeoSupporterBadge)가 선다. 팁 상품이 App Store 에서 와야 줄이 선다.
            LeeoTipJarLink<SlideSnapSpec>(tipJar: SlideSnapTip.tipJar)
            if SettingsGiftView.hasContent(purchases) {
                NavigationLink {
                    SettingsGiftView()
                } label: {
                    Label("선물하기", systemImage: "gift.fill")
                }
            }
            // 유료 앱일 때 산 사람은 되돌릴 구매가 없다. 나머지는 칸 끝에 복원을 둔다.
            if !purchases.isGrandfathered {
                Button {
                    Task {
                        await purchases.restore()
                        restoreMessage = purchases.tier == .free ? purchases.failureMessage : nil
                    }
                } label: {
                    HStack {
                        Label("구매 복원", systemImage: "arrow.clockwise")
                        Spacer()
                        if purchases.isWorking { ProgressView() }
                    }
                }
                .disabled(purchases.isWorking)
            }
        } header: {
            Text(LeeoTipText.planSection)
        } footer: {
            if purchases.isGrandfathered {
                Text("유료 앱일 때 장표스냅을 사 주셔서 Pro를 평생 그대로 써요. 고맙습니다.")
            } else if let restoreMessage {
                Text(restoreMessage)
            }
        }
    }

    /// 촬영 — 앱을 열면 무엇부터, 새 발표 이름은 무엇으로 (→ LaunchCamera.swift).
    private var captureSection: some View {
        Section {
            Picker(selection: $launchCamera) {
                ForEach(LaunchCamera.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("앱을 열면", systemImage: "camera")
            }
            Toggle(isOn: calendarBinding) {
                Label("캘린더 일정으로 이름 짓기", systemImage: "calendar.badge.clock")
            }
            // 캘린더가 여럿이면 어느 것이 강의 · 발표 일정인지 고른다. 켜져 있고 접근이 허락됐을 때만.
            if CalendarNaming.isEnabled {
                NavigationLink { CalendarChoiceView() } label: {
                    LabeledContent {
                        Text(verbatim: calendarSummary).lineLimit(1)
                    } label: {
                        Label("캘린더", systemImage: "calendar")
                    }
                }
            }
        } header: {
            Text("촬영")
        } footer: {
            Text(verbatim: [launchCamera.footer,
                            String(localized: "캘린더를 켜면 지금 진행 중인 일정 이름을 새 발표 이름으로 써요. 일정은 이 기기 안에서만 읽어요.")]
                .compactMap { $0 }.joined(separator: " "))
        }
        .alert("캘린더 접근이 허용되지 않았어요", isPresented: $showCalendarDenied) {
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("닫기", role: .cancel) {}
        } message: {
            Text("일정 이름을 쓰려면 설정에서 캘린더 전체 접근을 허용해 주세요.")
        }
    }

    /// 고른 캘린더 이름들. 고르지 않았으면(또는 고른 것이 다 지워졌으면) '모두'.
    private var calendarSummary: String {
        _ = chosenCalendars   // 고르고 돌아오면 다시 그린다
        guard let chosen = CalendarNaming.chosenCalendars(in: EKEventStore()) else { return String(localized: "모두") }
        return chosen.map(\.title).sorted().formatted(.list(type: .and, width: .narrow))
    }

    /// 켤 때 캘린더 접근을 묻는다. 거절했으면 켜지 않고 까닭을 알린다.
    private var calendarBinding: Binding<Bool> {
        Binding(get: { calendarNaming }, set: { on in
            guard on else { calendarNaming = false; return }
            Task {
                if await CalendarNaming.requestAccess() { calendarNaming = true } else { showCalendarDenied = true }
            }
        })
    }

    /// 의견 보내기 — 설정 첫 화면의 맨 아래. 아래에 버전(빌드 번호까지)을 적고, 7번 누르면 개발자 모드.
    private var feedbackSection: some View {
        Section {
            // 피드백 화면은 자기 NavigationStack 을 갖고 있어 시트로 띄운다.
            Button { showingFeedback = true } label: {
                Label("피드백 보내기", systemImage: "envelope.badge")
            }
            // 보낸 적이 있을 때만 보인다. 답장이 오면 숫자가 붙는다.
            LeeoSentFeedbackRow<SlideSnapSpec>()
            if let id = SlideSnapSpec.appStoreID,
               let url = URL(string: "https://apps.apple.com/app/id\(id)?action=write-review") {
                Link(destination: url) {
                    Label("리뷰 남기기", systemImage: "star")
                }
            }
            // Siri와 단축어 — 무엇을 말하면 되는지 (LeeoKit, 문구 원본은 SlideIntents.swift)
            NavigationLink { LeeoShortcutsView(appName: SlideSnapSpec.displayName) } label: {
                Label(LeeoShortcutsText.entry, systemImage: "square.2.layers.3d")
            }
            // 사진 앱 공유 창에서 장표스냅을 맨 앞에 두는 법 (LeeoKit, 아이폰 · 아이패드에만 있다)
            #if os(iOS)
            LeeoShareFavoriteRow()
            #endif
            // 베타 테스터 되기 — 조건이 맞는 사람에게만 보인다 (LeeoKit)
            LeeoBetaRow<SlideSnapSpec>()
            // 앞으로 만들 기능 — 원본은 SlideSnapRoadmap.swift
            NavigationLink { RoadmapScreen() } label: {
                Label(LeeoRoadmapText.entry, systemImage: "calendar")
            }
            // 함께 쓰는 앱 - 같은 사람이 만든 다른 앱 (LeeoKit)
            LeeoFamilySettingsRow<SlideSnapSpec>()
        } footer: {
            Text("\(String(localized: "버전")) \(Self.versionText)")
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .contentShape(Rectangle())
                .onTapGesture { handleVersionTap() }
        }
    }

    /// "1.0.11 (12)" — 문의할 때 빌드 번호까지 말할 수 있게.
    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    @ViewBuilder
    private var syncFooter: some View {
        if let error = cloudSync.lastError {
            Text(error).foregroundStyle(.red)
        } else if cloudSync.isEnabled, let last = cloudSync.lastSyncedAt {
            Text("마지막 동기화: \(last.formatted(.relative(presentation: .named)))")
        } else {
            Text("같은 Apple ID로 로그인한 iPhone·iPad·Mac에서 발표·장표·녹음을 함께 봐요. 사진과 녹음이 iCloud 저장 공간을 사용해요.")
        }
    }

    /// 버전 행 7번 탭 → 마스터(개발자) 모드 토글.
    private func handleVersionTap() {
        versionTapCount += 1
        guard versionTapCount >= 7 else { return }
        versionTapCount = 0
        masterModeEnabled.toggle()
        #if !os(visionOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        showMasterModeAlert = true
    }

}

/// 설정 ▸ 선물하기. 누르면 바로 칸(Plus · Pro)을 고르고 선물하는 한 화면이다(LeeoKit `LeeoGiftPickerView`).
/// 선물을 사면 App Store 오퍼 코드 링크가 나오고, 받은 사람은 App Store 에서 "사용" 한 번으로 열린다 —
/// 여는 것은 우리 코드가 아니라 App Store 다(지침 3.1.1).
/// ⚠️ 문구는 LeeoKit 카탈로그에 있다(`LeeoGiftText`) — 앱 카탈로그에 다시 적지 않는다.
struct SettingsGiftView: View {
    @ObservedObject private var purchases = PurchaseManager.shared
    /// 선물이 안 될 때의 문의 창(결제 번호 · 코드가 붙는다).
    @State private var showSupport = false

    /// 보낼 수 있는 선물, 싼 것부터: Plus 1개월 · 1년 · 평생, 그다음 Pro 1개월 · 1년 · 평생.
    /// 상품이 App Store 에서 왔거나 이미 보낸 · 준비 중인 결제가 있으면 선다. 처음 고른 줄은 맨 끝(Pro 평생)이다.
    private static func senders(_ purchases: PurchaseManager) -> [LeeoGiftStore] {
        let termOrder: [LeeoGiftTerm] = [.month, .year, .lifetime]
        func rank(_ gift: LeeoGiftStore) -> Int {
            (gift.config.tierName == "Plus" ? 0 : 10) + (termOrder.firstIndex(of: gift.config.term) ?? 0)
        }
        return purchases.gifts
            .filter { $0.isAvailable || $0.pendingCount > 0 || !$0.sentGifts.isEmpty }
            .sorted { rank($0) < rank($1) }
    }

    /// 설정에 선물 줄을 세울지. 상품이 App Store 에 서기 전에 이 빌드가 나가도 빈 줄은 보이지 않는다.
    static func hasContent(_ purchases: PurchaseManager) -> Bool {
        !senders(purchases).isEmpty
    }

    var body: some View {
        // 받기 링크는 아직 Pro 가 아닌 사람에게만 — 링크 없이 코드만 받은 사람을 위한 자리다.
        LeeoGiftPickerView<SlideSnapSpec>(gifts: Self.senders(purchases),
                                          showsRedeemLink: purchases.tier < .pro,
                                          onContactSupport: { showSupport = true })
            .sheet(isPresented: $showSupport) {
                LeeoFeedbackView<SlideSnapSpec>(initialType: .bug,
                                                extraInfo: purchases.gifts.flatMap(\.supportLines),
                                                initialCategory: .purchase)
            }
    }
}

// MARK: - 캘린더 고르기

/// 이름을 가져올 캘린더 고르기 (설정 ▸ 촬영 ▸ 캘린더). 계정별로 묶어 보여 주고 여럿을 고를 수 있다.
/// 하나도 고르지 않으면 모든 캘린더 — 처음 값이고, 지금까지와 같다.
private struct CalendarChoiceView: View {
    @AppStorage(CalendarNaming.calendarsKey) private var stored = ""
    @State private var groups: [(source: String, calendars: [EKCalendar])] = []

    private var chosen: Set<String> { CalendarNaming.decodeIDs(stored) }

    var body: some View {
        Form {
            Section {
                Button { stored = "" } label: {
                    row(title: String(localized: "모든 캘린더"), color: nil, isOn: chosen.isEmpty)
                }
            } footer: {
                Text("고른 캘린더의 일정만 새 발표 이름으로 써요. 강의 시간표처럼 따로 둔 캘린더가 있으면 그것만 골라 두세요.")
            }
            ForEach(groups, id: \.source) { group in
                Section {
                    ForEach(group.calendars, id: \.calendarIdentifier) { calendar in
                        Button { toggle(calendar.calendarIdentifier) } label: {
                            row(title: calendar.title, color: Color(cgColor: calendar.cgColor),
                                isOn: chosen.contains(calendar.calendarIdentifier))
                        }
                    }
                } header: {
                    Text(verbatim: group.source)
                }
            }
        }
        .navigationTitle("캘린더")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func row(title: String, color: Color?, isOn: Bool) -> some View {
        HStack(spacing: 12) {
            if let color {
                Circle().fill(color).frame(width: 12, height: 12).accessibilityHidden(true)
            }
            Text(verbatim: title).foregroundStyle(.primary)
            Spacer()
            if isOn {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func toggle(_ id: String) {
        var ids = chosen
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        stored = CalendarNaming.encodeIDs(ids)
    }

    /// 지금 있는 캘린더를 계정별로. 지워진 캘린더는 고른 것에서도 뺀다(안 보이는 것이 골라진 채 남지 않게).
    private func load() {
        let calendars = EKEventStore().calendars(for: .event)
        groups = Dictionary(grouping: calendars) { $0.source?.title ?? "" }
            .map { (source: $0.key, calendars: $0.value.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) }
            .sorted { $0.source.localizedStandardCompare($1.source) == .orderedAscending }
        let alive = chosen.intersection(calendars.map(\.calendarIdentifier))
        if alive != chosen { stored = CalendarNaming.encodeIDs(alive) }
    }
}
