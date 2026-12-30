//
//  SettingsView.swift
//  SlideSnap
//
//  설정 — 요금제와 응원 · 촬영 · 발표 동기화 · 지원 · 정보.
//  요금제와 응원 · 지원 · 정보 칸은 LeeoKit(`LeeoSettingsList`)이 모든 앱에서 같은 순서로 그린다. 여기는 이 앱만의 설정이다.
//

import SwiftUI
import EventKit
import LeeoKit

struct SettingsView: View {
    @EnvironmentObject private var cloudSync: CloudSync
    @ObservedObject private var purchases = PurchaseManager.shared
    @State private var showingManageSubscription = false
    /// 구독 중인 사람이 평생으로 옮겨 가는 시트 (→ LeeoGraduation).
    @State private var showingGraduation = false
    @State private var enablingSync = false
    @AppStorage(LaunchCamera.key) private var launchCamera: LaunchCamera = .always
    @AppStorage(CalendarNaming.key) private var calendarNaming = false
    @AppStorage(CalendarNaming.calendarsKey) private var chosenCalendars = ""
    @State private var showCalendarDenied = false
    @Environment(\.dismiss) private var dismiss

    /// LeeoKit 과 같은 키. 정보 칸의 버전 줄을 7번 누르면 켜진다.
    @AppStorage("dev.masterMode") private var masterModeEnabled = false

    var body: some View {
        NavigationStack {
            LeeoSettingsList(SlideSnapSpec.self) {
                planSection
            } content: {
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
                                LeeoRowLabel("지금 동기화", systemImage: "arrow.clockwise")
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

                if masterModeEnabled {
                    Section {
                        NavigationLink {
                            LeeoUsageStatsView<SlideSnapSpec>()
                        } label: {
                            Label("사용 통계", systemImage: "chart.bar.xaxis")
                        }
                    }
                }
            }
            .leeoDepth(showingGraduation)
            .navigationTitle("설정")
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

    @ViewBuilder
    private var planSection: some View {
        LeeoPlanSection<SlideSnapSpec>(tiers: ["Plus", "Pro"], plan: purchases.tier.plan,
                                       tipJar: purchases.tipJar, gifts: giftsForSale) {
            PaywallView()
        } manage: {
            if purchases.subscription != nil {
                Button(LeeoLadderText.manageSubscription) { showingManageSubscription = true }
                // 구독 중인 사람이 언제든 평생으로 옮겨 갈 수 있는 길. 졸업가 상품을 못 불러왔으면 세우지 않는다.
                if purchases.product(ProProduct.graduate) != nil {
                    Button(LeeoLadderText.switchToLifetimeEntry) { showingGraduation = true }
                }
            }
        }
        if purchases.isGrandfathered {
            Section {
                Text("유료 앱일 때 장표스냅을 사 주셔서 Pro를 평생 그대로 써요. 고맙습니다.")
            }
        }
    }

    /// 파는 선물, 싼 것부터: Plus 1개월 · 1년 · 평생, 그다음 Pro 1개월 · 1년 · 평생. 처음 고른 줄은 맨 끝(Pro 평생)이다.
    private var giftsForSale: [LeeoGiftStore] {
        let terms: [LeeoGiftTerm] = [.month, .year, .lifetime]
        func rank(_ gift: LeeoGiftStore) -> Int {
            (gift.config.tierName == "Plus" ? 0 : 10) + (terms.firstIndex(of: gift.config.term) ?? 0)
        }
        return purchases.gifts.sorted { rank($0) < rank($1) }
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
