import SwiftUI
import LeeoKit
import SlideSnapModels

/// 첫 화면 — 발표 목록
struct PresentationListView: View {

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var feedbackPrompt: FeedbackPromptManager
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var purchases: PurchaseManager

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var showingNewAlert = false
    @State private var newTitle = ""

    @State private var showingFeedback = false
    @State private var showingSettings = false
    /// 태그를 달려고 고른 발표
    @State private var taggingID: TaggingID?
    @State private var feedbackInitialType: FeedbackType = .improvement

    /// 목록/그리드 보기 선택(기억됨). 그리드는 썸네일 미리보기를 보여준다.
    @AppStorage("presentationsGridView") private var isGridView = true

    @State private var renamingID: UUID?
    @State private var renameText = ""

    /// 여러 발표를 골라 하나로 합치는 선택 모드.
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showingMergeConfirm = false

    @State private var showingPhotoImport = false
    @State private var importProgress: (done: Int, total: Int)?
    /// 사진 앱 공유로 받은 묶음을 처리 중인지(중복 처리 방지).
    @State private var isImportingShared = false

    @State private var searchText = ""

    /// 새 디자인(밀착 인화지) 미리 써 보기. 기본 꺼짐 — 꺼져 있으면 지금 화면 그대로다 (→ ContactSheet.swift).
    @AppStorage(Contact.switchKey) private var newDesign = false
    /// 새 디자인에서 검색칸을 펼쳤는가.
    @State private var contactSearching = false
    @FocusState private var contactSearchFocused: Bool

    #if DEBUG
    /// 스크린샷 데모 모드에서 띄우는 공유 화면.
    @State private var demoShareModel: ShareModel?
    /// 스크린샷 데모 모드에서 띄우는 발표 노트.
    @State private var demoNotesID: UUID?
    /// 스크린샷 데모 모드에서 띄우는 공부하기.
    @State private var demoStudyID: UUID?
    #endif

    @State private var path = NavigationPath()
    /// 아이폰 듀오를 폈을 때 결과 쪽 판에 펼친 발표와, 그 판에서 들어간 장표.
    @State private var shownID: UUID?
    @State private var resultPath: [SlideRoute] = []
    /// 접힌 채 맨 위에 보던 발표(와 장표). 펴는 순간 결과 쪽으로 옮긴다.
    @State private var stackTop: (presentation: UUID, slide: SlideRoute?)?
    @Environment(\.foldLayout) private var fold
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showingCamera = false
    @State private var cameraPresentationID: UUID?
    @State private var hasAutoLaunchedCamera = false
    /// 첫 실행 체험 안내(→ OnboardingView). 끝에서 고른 대로 닫힌 뒤 카메라나 사진 고르기를 연다.
    @State private var showingOnboarding = false
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @State private var afterOnboarding = OnboardingView.Outcome.skipped
    #endif
    @AppStorage("onboardingSeen") private var onboardingSeen = false
    /// 앱을 열면 무엇부터 보일지(설정 ▸ 촬영).
    @AppStorage(LaunchCamera.key) private var launchCamera: LaunchCamera = .always
    @State private var cameraCaptured = false
    @State private var cameraCreatedNew = false
    /// 무료 발표를 다 채워 새 발표 대신 가장 최근 발표에 이어 찍는 중인가.
    @State private var cameraOverLimit = false

    /// 무료 발표를 다 채워 막힌 자리의 페이월.
    @State private var paywallFeature: ProFeature?
    /// 즐겨찾기에 넣을 때마다 하나씩 올라 그 발표의 표지 위에서 별이 터진다.
    @State private var favoriteBursts: [UUID: Int] = [:]
    /// 찍은(공유받은) 장표를 가장 최근 발표에 담은 뒤 띄우는 페이월.
    @State private var showingSavedToRecentPaywall = false
    /// 첫 발표를 찍은 직후 한 번 띄우는 페이월 — 그때 찍은 장표 한 장. 무료 칸 사람에게 평생 한 번뿐이다.
    @State private var firstCaptureSlide: FirstCaptureSlide?
    @AppStorage("firstCapturePaywallShown") private var firstCapturePaywallShown = false
    /// Plus 평생 → Pro 평생 올리기 안내를 닫았는가. 한 번 닫으면 다시 서지 않는다.
    @AppStorage("proUpgradeNudgeDismissed") private var upgradeNudgeDismissed = false
    /// 안내가 섰다는 기록은 한 번만 — 목록을 스크롤할 때마다 다시 보내지 않게.
    @State private var upgradeNudgeLogged = false

    /// 이 시간 이내에 촬영이 이어지면 같은 발표로 묶는다.
    private static let groupingWindow: TimeInterval = 5 * 60

    var body: some View {
        // 아이폰 듀오를 펴면 고르는 쪽(왼쪽 · 아래)에 발표 목록, 결과 쪽(오른쪽 · 위)에 고른 발표의 장표.
        // 접혀 있거나 보통 아이폰이면 목록만 그린다. 지금 화면 그대로.
        Group {
            if isWidePad {
                // 넓은 아이패드: 접힌 선 없이 왼쪽 목록 | 오른쪽 고른 발표.
                HStack(spacing: 0) {
                    list.frame(width: 400)
                    Divider().ignoresSafeArea()
                    FoldPresentationPane(presentationID: shownPresentationID, path: $resultPath)
                }
            } else {
                FoldSplitView {
                    list
                } result: {
                    FoldPresentationPane(presentationID: shownPresentationID, path: $resultPath)
                }
            }
        }
        .onChange(of: split) { _, unfolded in
            guard unfolded, !path.isEmpty, let top = stackTop else { return }
            shownID = top.presentation
            resultPath = top.slide.map { [$0] } ?? []
            path = NavigationPath()
        }
    }

    /// 넓은 아이패드 · Mac · Vision Pro 인가. Slide Over · 좁은 분할에서는 아이폰처럼 밀어 넣는다.
    private var isWidePad: Bool {
        [.pad, .mac, .vision].contains(UIDevice.current.userInterfaceIdiom) && sizeClass == .regular
    }
    /// 두 칸으로 서는가: 펼친 듀오이거나 넓은 아이패드.
    private var split: Bool { fold.isUnfolded || isWidePad }

    /// 결과 쪽에 설 발표. 고른 것이 지워졌으면 맨 위 발표.
    private var shownPresentationID: UUID? {
        if let shownID, store.presentation(shownID) != nil { return shownID }
        return store.presentations.first?.id
    }

    /// 발표를 연다: 접혀 있으면 밀어 넣고, 펴져 있으면 결과 쪽 판에 펼친다.
    private func open(_ id: UUID) {
        if split {
            shownID = id
            resultPath = []
        } else {
            path.append(id)
        }
    }

    /// 장표를 연다(검색 결과): 펴져 있으면 결과 쪽 판에서 그 발표의 장표로 들어간다.
    private func openSlide(_ route: SlideRoute) {
        if split {
            shownID = route.presentationID
            resultPath = [route]
        } else {
            path.append(route)
        }
    }

    /// 접혀 있으면 지금처럼 밀어 넣는 링크, 펴져 있으면 결과 쪽 판에 여는 단추.
    @ViewBuilder
    private func openLink<Label: View>(_ value: some Hashable, open: @escaping () -> Void,
                                       @ViewBuilder label: () -> Label) -> some View {
        if split {
            Button(action: open) {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: value, label: label)
        }
    }

    /// 목록 화면 전체. 수식어를 갈래(길 · 띄우기 · 알림창 · 반응)마다 나눠 둔다 —
    /// 한 식에 다 이어 두면 타입 검사가 1초 가까이 걸린다.
    private var list: some View {
        NavigationStack(path: $path) {
            reacting(alerting(presenting(routed)))
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DemoMode.step)) { note in
            switch note.object as? String {
            case "pop":
                if !path.isEmpty { path.removeLast() }
            case "search":
                // 사람이 치듯 한 글자씩
                let query = DemoMode.searchQuery
                for n in 1...max(query.count, 1) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.09) {
                        searchText = String(query.prefix(n))
                    }
                }
            default: break
            }
        }
        #endif
    }

    /// 피드백 · 설정 · 태그 시트가 떠 있는 동안 목록이 뒤로 물러난다(피사계 심도).
    private var sheetIsUp: Bool { showingFeedback || showingSettings || taggingID != nil }

    /// 내용 · 제목 · 검색 · 다음 화면으로 가는 길 · 툴바.
    private var routed: some View {
        chrome(content
            .leeoDepth(sheetIsUp)
            .navigationTitle(isSelecting ? String(localized: "\(selectedIDs.count)개 선택") : "")
            .navigationBarTitleDisplayMode(.inline))
        .navigationDestination(for: UUID.self) { id in
            PresentationDetailView(presentationID: id)
                .onAppear { stackTop = (id, nil) }
        }
        .navigationDestination(for: SlideRoute.self) { route in
            SlideDetailView(presentationID: route.presentationID, slideID: route.slideID)
                .onAppear { stackTop = (route.presentationID, route) }
        }
        .toolbar { toolbarContent }
    }

    /// 화면 틀. 지금 화면은 내비게이션 막대와 검색칸, 새 디자인은 검은 바탕에 제목 줄과 아래 셔터.
    @ViewBuilder
    private func chrome(_ base: some View) -> some View {
        if newDesign {
            base
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { contactHeader }
                .safeAreaInset(edge: .bottom, spacing: 0) { contactFooter }
                .background(Contact.ink.ignoresSafeArea())
        } else {
            base.searchable(text: $searchText, prompt: "장표 텍스트·제목 검색")
        }
    }

    /// 카메라 · 사진 · 피드백 · 설정 · 페이월처럼 위로 띄우는 화면.
    private func presenting(_ base: some View) -> some View {
        base
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showingCamera, onDismiss: cameraFinished) {
            if let cameraPresentationID {
                CameraCaptureView(presentationID: cameraPresentationID,
                                  onCapture: { cameraCaptured = true },
                                  continueCandidate: cameraCreatedNew ? ContinueCapture.candidate(in: store.ownPresentations) : nil,
                                  onContinue: continueCapture)
                // 아이폰 듀오를 펴면 카메라는 고르는 쪽 판에만 선다.
                .foldConfined()
            }
        }
        .fullScreenCover(isPresented: $showingOnboarding, onDismiss: {
            switch afterOnboarding {
            case .camera: openCamera()
            case .photos: showingPhotoImport = true
            case .skipped: break
            }
        }) {
            OnboardingView { outcome, sample in
                // 이 안내는 처음 한 번만 뜬다 (needsOnboarding) — 허브 품질 탭의 온보딩 칸
                LeeoAnalyticsCenter.track(.custom(name: outcome == .skipped ? "onboarding_skipped" : "onboarding_completed", parameters: [:]))
                onboardingSeen = true
                afterOnboarding = outcome
                showingOnboarding = false
                // 해 본 장표는 예시 발표로 남긴다 — 찍을 장표가 눈앞에 없어도 앱이 비어 있지 않게.
                if let sample {
                    Task { await store.addSample(title: String(localized: "예시 발표"), image: sample.photo, quad: sample.quad) }
                }
            }
        }
        #endif
        .sheet(isPresented: $showingPhotoImport) {
            PhotoImportPicker { providers in
                importPhotos(providers)
            }
            .ignoresSafeArea()
        }
        .overlay { importOverlay }
        #if DEBUG
        .sheet(item: $demoShareModel) { model in
            ShareView(model: model)
        }
        .sheet(isPresented: Binding(get: { demoNotesID != nil }, set: { if !$0 { demoNotesID = nil } })) {
            if let demoNotesID { PresentationNotesView(presentationID: demoNotesID) }
        }
        .fullScreenCover(isPresented: Binding(get: { demoStudyID != nil }, set: { if !$0 { demoStudyID = nil } })) {
            if let demoStudyID {
                // 새 디자인은 답을 가린 첫 모습이 요점이라 펼치지 않는다.
                StudyView(presentationID: demoStudyID, startIndex: 3, startRevealed: !newDesign)
                    .environmentObject(store)
                    .environmentObject(purchases)
            }
        }
        #endif
        .sheet(isPresented: $showingFeedback) {
            FeedbackView(initialType: feedbackInitialType)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(item: $taggingID) { SlideTagsView(presentationID: $0.id) }
        .paywall(for: $paywallFeature)
        .sheet(isPresented: $showingSavedToRecentPaywall) {
            PaywallView(highlight: .unlimitedPresentations, savedToRecent: true)
        }
        .sheet(item: $firstCaptureSlide) { PaywallView(highlight: .enhance, ownSlide: $0.image) }
    }

    /// 알림창 — 의견 부탁 · 새 발표 · 제목 수정 · 합치기.
    private func alerting(_ base: some View) -> some View {
        base
        .alert("사용하시면서 어떠세요?", isPresented: nudgeBinding) {
            Button("의견 남기기") {
                feedbackPrompt.dismiss()
                feedbackInitialType = .improvement
                showingFeedback = true
            }
            Button("다음에 할게요", role: .cancel) {
                feedbackPrompt.dismiss()
            }
            Button("다시 묻지 않기", role: .destructive) {
                feedbackPrompt.optOut()
            }
        }
        .alert("새 발표", isPresented: $showingNewAlert) {
            TextField("발표 제목", text: $newTitle)
            Button("만들기") {
                store.addPresentation(title: newTitle)
            }
            Button("취소", role: .cancel) {}
        }
        .alert("발표 제목 수정", isPresented: renameBinding) {
            TextField("발표 제목", text: $renameText)
            Button("저장") {
                if let id = renamingID {
                    store.renamePresentation(id, to: renameText)
                }
            }
            Button("취소", role: .cancel) {}
        }
        .alert("발표 합치기", isPresented: $showingMergeConfirm) {
            Button("합치기") { mergeSelected() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("선택한 \(selectedIDs.count)개 발표를 하나로 합칩니다.\n장표는 목록 순서대로 이어 붙고, 되돌릴 수 없어요.")
        }
    }

    /// 처음 열릴 때 · 앞으로 돌아올 때 · 딥링크에 반응한다.
    private func reacting(_ base: some View) -> some View {
        base
        .onAppear {
            guard !hasAutoLaunchedCamera else { return }
            hasAutoLaunchedCamera = true
            #if DEBUG
            if let screen = DemoMode.screen {
                showDemo(screen)
                return
            }
            #endif
            // 공유로 넘어온 사진이 있어 열린 경우엔 카메라 대신 그 사진부터 정리한다.
            if !ShareInbox.pendingManifests().isEmpty {
                importSharedPhotos()
            } else if needsOnboarding {
                showingOnboarding = true
            } else if router.cameraLaunchRequest > 0
                        || launchCamera.opensCamera(lastCapture: store.ownPresentations.first?.slides.last?.createdAt,
                                                    hasPresentations: !store.ownPresentations.isEmpty) {
                // 설정을 꺼 두었어도 위젯 · 단축어로 '찍으려고' 열었으면 연다(화면이 서기 전에 온 요청).
                openCamera()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                feedbackPrompt.registerLaunch()
                // 공유 후 앱이 자동으로 열리지 못했더라도 사용자가 앱을 열면 가져간다.
                importSharedPhotos()
            }
        }
        .onChange(of: router.sharedImportRequest) { _, _ in
            importSharedPhotos()
        }
        .onChange(of: router.cameraLaunchRequest) { _, _ in
            openCamera()   // 위젯 등 딥링크로 카메라 즉시 실행
        }
        .onChange(of: router.slideRequest) { _, route in
            // Spotlight · Siri 에서 고른 장표를 연다. 보던 화면은 접고 그 장표로 간다.
            guard let route else { return }
            path = NavigationPath()
            openSlide(route)
            router.slideRequest = nil
        }
    }

    // MARK: - 툴바

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("취소", systemImage: "xmark") { exitSelection() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingMergeConfirm = true
                } label: {
                    Label {
                        Text(selectedIDs.count >= 2 ? "합치기 (\(selectedIDs.count))" : "합치기" as LocalizedStringKey)
                            .fontWeight(.semibold)
                    } icon: {
                        Image(systemName: "arrow.triangle.merge")
                    }
                }
                .disabled(selectedIDs.count < 2)
            }
        } else {
            // 늘 보이는 것은 둘뿐이다 — 가끔 쓰는 것은 모두 '더 보기' 안에, 찍기만 밖에.
            ToolbarItem(placement: .topBarTrailing) {
                if Capture.isAvailable {
                    Button {
                        openCamera()
                    } label: {
                        Image(systemName: "camera.fill")
                    }
                    .accessibilityLabel("촬영하기")
                    .keyboardShortcut("k")
                } else {
                    // 찍지 못하는 기기(Mac · Vision Pro)에서는 가져오기가 첫 동작이다.
                    Button {
                        importFromPhotos()
                    } label: {
                        Image(systemName: newPresentationIcon("photo.on.rectangle.angled"))
                    }
                    .accessibilityLabel("사진에서 가져오기")
                }
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
        }
    }

    /// 더 보기 — 새 발표 · 보기 방식 · 합치기 · 설정.
    private var moreMenu: some View {
        Menu {
            Section {
                if Capture.isAvailable {
                    Button {
                        importFromPhotos()
                    } label: {
                        Label("사진에서 가져오기", systemImage: newPresentationIcon("photo.on.rectangle.angled"))
                    }
                }
                Button {
                    guard allowsNewPresentation() else { return }
                    newTitle = Store.defaultTitle()
                    showingNewAlert = true
                } label: {
                    Label("빈 발표 만들기", systemImage: newPresentationIcon("rectangle.badge.plus"))
                }
                .keyboardShortcut("n")
            }
            if !store.presentations.isEmpty {
                Picker(selection: $isGridView.animation(.easeInOut(duration: 0.2))) {
                    Label("목록으로 보기", systemImage: "list.bullet").tag(false)
                    Label("그리드로 보기", systemImage: "square.grid.2x2").tag(true)
                } label: {
                    EmptyView()
                }
            }
            Section {
                if store.presentations.count >= 2 {
                    Button {
                        enterSelection()
                    } label: {
                        Label("발표 합치기", systemImage: "arrow.triangle.merge")
                    }
                }
                Button {
                    showingSettings = true
                } label: {
                    Label("설정", systemImage: "gearshape")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("더 보기")
    }

    private func importFromPhotos() {
        guard allowsNewPresentation() else { return }
        showingPhotoImport = true
    }

    // MARK: - 무료 발표 한도

    /// 새 발표를 하나 더 만들 수 있는가. 아니면 페이월을 띄우고 false.
    /// 이미 있는 발표를 보고 · 내보내고 · 지우고 · 합치는 일은 막지 않는다.
    private func allowsNewPresentation() -> Bool {
        if purchases.canAddPresentation(having: store.ownPresentations.count) { return true }
        paywallFeature = .unlimitedPresentations
        return false
    }

    /// 새 발표를 만드는 메뉴의 아이콘. 무료 발표를 다 채웠으면 자물쇠.
    private func newPresentationIcon(_ icon: String) -> String {
        purchases.canAddPresentation(having: store.ownPresentations.count) ? icon : "lock.fill"
    }

    // MARK: - 발표 선택·병합

    private func enterSelection() {
        selectedIDs = []
        withAnimation(.easeInOut(duration: 0.2)) { isSelecting = true }
    }

    private func exitSelection() {
        withAnimation(.easeInOut(duration: 0.2)) { isSelecting = false }
        selectedIDs = []
    }

    private func toggleSelect(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    /// 선택한 발표들을 하나로 합치고, 합쳐진 발표로 이동한다.
    private func mergeSelected() {
        guard let merged = store.mergePresentations(selectedIDs) else { return }
        LeeoUsageReporter(spec: SlideSnapSpec.self).logEventInBackground("merge")
        exitSelection()
        open(merged)
    }

    /// 선택 모드에서 각 발표 앞에 붙는 체크 표시.
    @ViewBuilder
    private func selectionMark(_ id: UUID) -> some View {
        let on = selectedIDs.contains(id)
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(on ? Color.accentColor : Color.secondary)
            .accessibilityHidden(true)   // 선택 여부는 행의 '선택됨' 특성으로 읽는다
    }

    /// 처음 온 사람인가 — 찍는 기기에서, 발표가 하나도 없고, 안내를 아직 못 봤고, 위젯 · 단축어로 찍으러 온 게 아니다.
    /// 이미 발표가 있는 사람(안내가 생기기 전부터 쓰던 사람)은 본 것으로 치고 넘어간다.
    private var needsOnboarding: Bool {
        guard Capture.isAvailable, !onboardingSeen else { return false }
        guard store.presentations.isEmpty else {
            onboardingSeen = true
            return false
        }
        return router.cameraLaunchRequest == 0
    }

    /// 넛지는 목록 화면에 머물러 있고(카메라·다른 시트가 없고) 아직 노출 대상일 때만 띄운다.
    private var nudgeBinding: Binding<Bool> {
        Binding(
            get: {
                #if DEBUG
                if DemoMode.screen != nil { return false }   // 스크린샷에 팝업이 찍히지 않게
                #endif
                return feedbackPrompt.shouldPrompt
                    && !showingCamera && !showingOnboarding && !showingFeedback && !showingSettings
                    && !showingNewAlert && path.isEmpty
                    && paywallFeature == nil && !showingSavedToRecentPaywall && firstCaptureSlide == nil
            },
            // 닫는 것은 알림창의 단추들이 한다(dismiss · optOut). 여기서 상태를 바꾸지 않는다 —
            // 카메라 · 시트가 떠서 알림창이 내려갈 때 SwiftUI 가 화면을 그리는 중에 false 를 쓰는데,
            // 그때 바꾸면 '그리는 중 게시' 경고가 나고, 보지도 못한 권유가 닫힌 것으로 처리된다.
            set: { _ in }
        )
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renamingID != nil },
            set: { if !$0 { renamingID = nil } }
        )
    }

    private func startRename(_ presentation: Presentation) {
        renameText = presentation.title
        renamingID = presentation.id
    }

    // MARK: - 화면 내용

    @ViewBuilder
    private var content: some View {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            searchResults
        } else if store.presentations.isEmpty {
            if Capture.isAvailable {
                ContentUnavailableView {
                    Label("발표가 없습니다", systemImage: "rectangle.on.rectangle.angled")
                } description: {
                    Text("강의 장표를 찍거나, 찍어 둔 사진을 가져오세요.")
                } actions: {
                    // 새 디자인은 아래 셔터가 "장표 찍기" 다.
                    if !newDesign {
                        Button("장표 찍기", systemImage: "camera") { openCamera() }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("사진에서 가져오기", systemImage: "photo.on.rectangle.angled") { showingPhotoImport = true }
                }
            } else {
                // Mac · Vision Pro: 찍는 곳이 아니라 공부하는 곳이다.
                ContentUnavailableView {
                    Label("iPhone에서 찍은 장표로 공부해요", systemImage: "graduationcap")
                } description: {
                    Text("설정에서 iCloud 동기화를 켜면 iPhone·iPad로 찍은 강의 장표가 여기에 모여요. 사진에서 가져와도 돼요.")
                } actions: {
                    Button("설정 열기", systemImage: "gearshape") { showingSettings = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else if newDesign {
            contactList
        } else if isGridView {
            presentationsGrid
        } else {
            presentationsList
        }
    }

    // MARK: - 새 디자인: 밀착 인화지 (→ ContactSheet.swift)

    /// 강의마다 번호 붙은 장표가 한 줄로 선다. 색 표지 카드 · 목록/그리드 고르기는 없다.
    private var contactList: some View {
        List {
            if showsUpgradeNudge {
                upgradeNudge
                    .listRowSeparator(.hidden)
                    .listRowBackground(Contact.ink)
            }
            ForEach(store.presentations) { presentation in
                let shown = split && !isSelecting && presentation.id == shownPresentationID
                let picked = isSelecting && selectedIDs.contains(presentation.id)
                Button {
                    if isSelecting { toggleSelect(presentation.id) } else { open(presentation.id) }
                } label: {
                    ContactLectureRow(presentation: presentation, shown: shown,
                                      picked: isSelecting ? picked : nil, image: store.loadImage)
                }
                .buttonStyle(.plain)
                .listRowBackground(Contact.ink)
                .listRowSeparatorTint(Contact.line)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .accessibilityAddTraits(shown || picked ? .isSelected : [])
                .swipeActions(edge: .leading) {
                    if !isSelecting {
                        Button {
                            startRename(presentation)
                        } label: {
                            Label("이름 변경", systemImage: "pencil")
                        }
                        .tint(Contact.line)
                    }
                }
                .contextMenu {
                    if !isSelecting {
                        favoriteButton(presentation)
                        tagButton(presentation)
                        Button {
                            startRename(presentation)
                        } label: {
                            Label("이름 변경", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            store.deletePresentation(presentation.id)
                        } label: {
                            Label("삭제", systemImage: "trash")
                        }
                    }
                }
            }
            .onDelete(perform: isSelecting ? nil : delete)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// 새 디자인에서 검색칸이 펼쳐져 있는가(치는 중이거나 찾는 말이 있다).
    private var contactSearchActive: Bool { contactSearching || !searchText.isEmpty }

    /// 위 줄: 목록 제목(저장된 장표), 검색, 더 보기(사진에서 가져오기 · 빈 발표 · 합치기 · 설정). 합칠 발표를 고르는 중이면 취소 · 합치기.
    private var contactHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if isSelecting {
                    Button("취소") { exitSelection() }
                    Spacer(minLength: 8)
                    Text("\(selectedIDs.count)개 선택")
                        .font(Contact.mono(.body))
                        .foregroundStyle(Contact.film)
                        .leeoRolling(selectedIDs.count)
                    Spacer(minLength: 8)
                    Button {
                        showingMergeConfirm = true
                    } label: {
                        Text(selectedIDs.count >= 2 ? "합치기 (\(selectedIDs.count))" : "합치기" as LocalizedStringKey)
                            .fontWeight(.bold)
                    }
                    .disabled(selectedIDs.count < 2)
                    .opacity(selectedIDs.count < 2 ? 0.45 : 1)
                } else {
                    Text("저장된 장표")
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button {
                        if contactSearchActive {
                            searchText = ""
                            contactSearching = false
                        } else {
                            contactSearching = true
                            contactSearchFocused = true
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("장표 텍스트·제목 검색")
                    .keyboardShortcut("f")
                    contactMoreMenu
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Contact.paper)
            .frame(minHeight: 44)
            if contactSearchActive, !isSelecting {
                HStack(spacing: 8) {
                    TextField("장표 텍스트·제목 검색", text: $searchText)
                        .focused($contactSearchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .foregroundStyle(Contact.paper)
                    Button {
                        searchText = ""
                        contactSearching = false
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Contact.film)
                    .accessibilityLabel("닫기")
                }
                .overlay(alignment: .bottom) { Rectangle().fill(Contact.paper).frame(height: 1) }
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .background(Contact.ink)
    }

    private var contactMoreMenu: some View {
        Menu {
            Button {
                guard allowsNewPresentation() else { return }
                showingPhotoImport = true
            } label: {
                Label("사진에서 가져오기", systemImage: newPresentationIcon("photo.on.rectangle.angled"))
            }
            Button {
                guard allowsNewPresentation() else { return }
                newTitle = Store.defaultTitle()
                showingNewAlert = true
            } label: {
                Label("빈 발표 만들기", systemImage: newPresentationIcon("rectangle.badge.plus"))
            }
            .keyboardShortcut("n")
            if store.presentations.count >= 2 {
                Button {
                    enterSelection()
                } label: {
                    Label("발표 합치기", systemImage: "arrow.triangle.merge")
                }
            }
            Divider()
            Button {
                showingSettings = true
            } label: {
                Label("설정", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("더 보기")
    }

    /// 아래 가운데 셔터. 찍는 기기에서만, 고르는 중 · 찾는 중에는 비킨다.
    @ViewBuilder
    private var contactFooter: some View {
        if Capture.isAvailable, !isSelecting, !contactSearchActive {
            ContactShutter { openCamera() }
                .keyboardShortcut("k")
                .padding(.top, 8)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
                .background(Contact.ink)
        }
    }

    // MARK: - 그리드 보기 (썸네일)

    private var presentationsGrid: some View {
        ScrollView {
            // 아주 큰 글자에서는 한 줄에 카드 하나 — 두 칸이면 제목 · 날짜가 서너 글자에서 잘린다.
            if showsUpgradeNudge {
                upgradeNudge
                    .padding([.horizontal, .top])
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 300 : 150), spacing: 14)], spacing: 14) {
                ForEach(store.presentations) { presentation in
                    if isSelecting {
                        Button {
                            toggleSelect(presentation.id)
                        } label: {
                            presentationCard(presentation)
                                .overlay(alignment: .topLeading) {
                                    selectionMark(presentation.id)
                                        .padding(6)
                                        .background(.black.opacity(0.35), in: Circle())
                                        .padding(6)
                                }
                                .overlay {
                                    if selectedIDs.contains(presentation.id) {
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.accentColor, lineWidth: 3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedIDs.contains(presentation.id) ? .isSelected : [])
                    } else {
                        openLink(presentation.id, open: { open(presentation.id) }) {
                            presentationCard(presentation)
                        }
                        .buttonStyle(.plain)
                        .overlay {
                            if split && presentation.id == shownPresentationID {
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.accentColor, lineWidth: 3)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityAddTraits(split && presentation.id == shownPresentationID ? .isSelected : [])
                        .contextMenu {
                            favoriteButton(presentation)
                            tagButton(presentation)
                            Button {
                                startRename(presentation)
                            } label: {
                                Label("이름 변경", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                store.deletePresentation(presentation.id)
                            } label: {
                                Label("삭제", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding()
        }
    }

    private func presentationCard(_ presentation: Presentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // 썸네일은 overlay 로 얹어야 칸 크기를 넘지 않는다(ZStack 에 두면 scaledToFill 한
            // 그림 폭만큼 카드가 늘어나 옆 칸·화면 밖으로 삐져나간다).
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.secondarySystemBackground))
                .frame(maxWidth: .infinity)
                .frame(height: 130)
                .overlay {
                    SlideThumb(image: coverImage(presentation), placeholderIcon: "rectangle.on.rectangle.angled",
                               placeholder: .clear)
                        .font(.largeTitle)
                }
                .accessibilityHidden(true)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottomTrailing) {
                Text("\(presentation.slides.count)장")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if presentation.isFavorite { StarBadge(size: 13).padding(3) }
            }
            .leeoBurst(trigger: favoriteBursts[presentation.id, default: 0], symbol: "star.fill", color: .yellow)

            VStack(alignment: .leading, spacing: 2) {
                Text(presentation.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text(Self.dateString(presentation.createdAt))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                tagLineLabel(presentation)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 발표 대표 썸네일 — 첫 장표의 썸네일.
    private func coverImage(_ presentation: Presentation) -> UIImage? {
        guard let first = presentation.slides.first else { return nil }
        return store.loadImage(first.thumbFile)
    }

    // MARK: - 목록 보기

    private var presentationsList: some View {
        List {
            if showsUpgradeNudge {
                upgradeNudge
                    .listRowSeparator(.hidden)
            }
            ForEach(store.presentations) { presentation in
                if isSelecting {
                    Button {
                        toggleSelect(presentation.id)
                    } label: {
                        HStack(spacing: 12) {
                            selectionMark(presentation.id)
                            row(presentation)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedIDs.contains(presentation.id) ? .isSelected : [])
                } else {
                    openLink(presentation.id, open: { open(presentation.id) }) {
                        row(presentation)
                    }
                    // 펼친 화면에서 결과 쪽에 열린 발표
                    .listRowBackground(split && presentation.id == shownPresentationID
                                       ? Color.accentColor.opacity(0.15) : nil)
                    .accessibilityAddTraits(split && presentation.id == shownPresentationID ? .isSelected : [])
                    .swipeActions(edge: .leading) {
                        Button {
                            startRename(presentation)
                        } label: {
                            Label("이름 변경", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        favoriteButton(presentation)
                        tagButton(presentation)
                        Button {
                            startRename(presentation)
                        } label: {
                            Label("이름 변경", systemImage: "pencil")
                        }
                    }
                }
            }
            .onDelete(perform: isSelecting ? nil : delete)
        }
    }

    // MARK: - Plus 평생 → Pro 올리기

    /// Plus 평생을 가진 사람(대부분 행사 코드로 받았다)에게 Pro 가 무엇을 더 여는지 한 번 알린다.
    /// 잠긴 녹음 · 요약 단추를 스스로 눌러 보기 전에는 Pro 를 볼 길이 없었다.
    /// 자기 발표가 하나라도 있을 때만 — 앱을 막 깐 사람에게 처음부터 더 사라고 하지 않는다.
    private var showsUpgradeNudge: Bool {
        !upgradeNudgeDismissed && !isSelecting
            && purchases.isKnown && purchases.tier == .plus && purchases.ownsPlusLifetime
            && purchases.product(ProProduct.upgrade) != nil
            && !store.ownPresentations.isEmpty
    }

    private var upgradeNudge: some View {
        let price = purchases.product(ProProduct.upgrade)?.displayPrice ?? ""
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform.badge.mic")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("강의에서 한 말까지 장표 옆에")
                    .font(.body.weight(.semibold))
                Text("Pro는 찍으며 녹음하고 받아써서 장표마다 붙이고, 기기 안에서 요약까지 해요. Plus 평생이 있어 차액 \(price)만 내면 돼요.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Pro 살펴보기") {
                    LeeoAnalyticsCenter.track(.custom(name: "pro_upgrade_nudge_opened", parameters: [:]))
                    paywallFeature = .recording
                }
                .buttonStyle(.borderedProminent)
                .font(.body.weight(.semibold))
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Button {
                LeeoAnalyticsCenter.track(.custom(name: "pro_upgrade_nudge_dismissed", parameters: [:]))
                withAnimation(.snappy) { upgradeNudgeDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("닫기")
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear {
            guard !upgradeNudgeLogged else { return }
            upgradeNudgeLogged = true
            LeeoAnalyticsCenter.track(.custom(name: "pro_upgrade_nudge_shown", parameters: [:]))
        }
    }

    // MARK: - 검색 결과

    @ViewBuilder
    private var searchResults: some View {
        let results = store.searchSlides(searchText)
        let empty = Store.emptyPresentations(store.presentations, matching: searchText)
        if results.isEmpty, empty.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            contactPlain(List {
                Group {
                    ForEach(empty) { presentation in
                        openLink(presentation.id, open: { open(presentation.id) }) { row(presentation) }
                    }
                    ForEach(results) { result in
                        let route = SlideRoute(presentationID: result.presentationID, slideID: result.id)
                        openLink(route, open: { openSlide(route) }) { searchRow(result) }
                    }
                }
                .listRowBackground(newDesign ? Contact.ink : nil)
                .listRowSeparatorTint(newDesign ? Contact.line : nil)
            })
        }
    }

    /// 새 디자인에서는 검색 결과도 둥근 카드 없이 검은 바탕 위의 줄로 놓는다. 지금 화면은 그대로.
    @ViewBuilder
    private func contactPlain(_ list: some View) -> some View {
        if newDesign {
            list.listStyle(.plain).scrollContentBackground(.hidden)
        } else {
            list
        }
    }

    private func searchRow(_ result: SlideSearchResult) -> some View {
        HStack(spacing: 12) {
            SlideThumb(image: store.loadImage(result.slide.thumbFile))
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(result.presentationTitle) · \(result.slideNumber)번")
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                // 글자를 읽지 못하는 언어에서는 "텍스트 없음" 도 틀린 말이라 줄째로 뺀다
                if !result.snippet.isEmpty || ImageProcessor.readsPrimaryLanguage {
                    Text(result.snippet.isEmpty ? String(localized: "(텍스트 없음)") : result.snippet)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 사진 가져오기

    @ViewBuilder
    private var importOverlay: some View {
        if let importProgress {
            ZStack {
                LeeoScrim()
                VStack(spacing: 14) {
                    ProgressView(value: Double(importProgress.done), total: Double(max(importProgress.total, 1)))
                        .progressViewStyle(.circular)
                    Text("사진 가져오는 중 \(importProgress.done)/\(importProgress.total)")
                        .font(.body.weight(.semibold))
                        .leeoRolling(importProgress.done)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    /// 고른 사진들로 새 발표를 만들어 넣고, 처리가 끝나면 그 발표로 이동합니다.
    private func importPhotos(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else { return }
        UsageLog.event("photo_import")
        // 한 장이라도 들어와야 목록에 올라가도록 초안으로 시작한다(0장 발표 깜빡임 방지).
        let presentation = store.beginDraftPresentation(title: Store.defaultTitle())
        Task {
            await store.importImages(providers, to: presentation.id) { done, total in
                importProgress = (done, total)
            }
            importProgress = nil
            // 한 장도 못 넣었으면 빈 발표를 지운다.
            if store.presentation(presentation.id)?.slides.isEmpty ?? true {
                store.deletePresentation(presentation.id)
            } else {
                open(presentation.id)
                UsageLog.snapshot(store, now: true)
                // 핵심 행동 — 장표가 실제로 들어왔다(허브 '새로 온 사람이 남나').
                LeeoAnalyticsCenter.track(.coreAction("import"))
            }
        }
    }

    /// 공유 익스텐션이 수신함에 넣어 둔 사진 묶음들을 발표로 만들고, 마지막 발표로 이동한다.
    private func importSharedPhotos() {
        guard !isImportingShared, !ShareInbox.pendingManifests().isEmpty else { return }
        isImportingShared = true
        // 공유하러 나갔다 온 사이 열려 있던 카메라는 닫는다(안 찍었으면 초안도 같이 버려진다).
        showingCamera = false
        path = NavigationPath()
        UsageLog.event("share_import")
        Task {
            var lastID: UUID?
            var savedToRecent = false
            // 처리하는 사이 또 공유가 들어올 수 있으니 수신함이 빌 때까지 돈다.
            while let manifest = ShareInbox.pendingManifests().first {
                // 무료 발표를 다 채웠으면 받은 사진은 버리지 않고 가장 최근 발표 뒤에 붙인다.
                let recent = purchases.canAddPresentation(having: store.ownPresentations.count) ? nil : store.presentations.first?.id
                if let id = await store.importSharedBatch(manifest, into: recent, allowsEnhance: purchases.allows(.enhance),
                                                          onProgress: { done, total in importProgress = (done, total) }) {
                    lastID = id
                    if recent != nil { savedToRecent = true }
                }
            }
            importProgress = nil
            isImportingShared = false
            if let lastID {
                path = NavigationPath()
                open(lastID)
                LeeoAnalyticsCenter.track(.coreAction("import"))
            }
            if savedToRecent { showingSavedToRecentPaywall = true }
        }
    }

    #if DEBUG
    /// 스크린샷 데모 모드 — 실행 인자로 정한 화면을 바로 띄운다.
    private func showDemo(_ screen: DemoMode.Screen) {
        #if targetEnvironment(macCatalyst)
        // Mac 제출 규격(2880×1800)이 Retina 에서 창 그대로 나오게 창을 1440×900 에 묶는다.
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let size = CGSize(width: 1440, height: 900)
            scene.sizeRestrictions?.minimumSize = size
            scene.sizeRestrictions?.maximumSize = size
        }
        #endif
        let first = store.presentations.first
        if let first {
            for (index, memo) in DemoMode.memos where index < first.slides.count {
                store.setMemo(memo, slideID: first.slides[index].id, presentationID: first.id)
            }
            if let notes = DemoMode.notes { applyDemoNotes(notes, to: first) }
        }
        switch screen {
        case .list:
            isGridView = true
        case .detail:
            if let first { open(first.id) }
        case .slide(let index):
            if let first, index < first.slides.count {
                let route = SlideRoute(presentationID: first.id, slideID: first.slides[index].id)
                if split { openSlide(route) } else { path.append(first.id); path.append(route) }
            }
        case .notes:
            if let first { demoNotesID = first.id }
        case .search(let query):
            searchText = query
        case .paywall:
            paywallFeature = .unlimitedPresentations
        case .firstCapture:
            if let slide = first?.slides.first,
               let image = UIImage(contentsOfFile: store.imageURL(slide.correctedFile).path) {
                firstCaptureSlide = FirstCaptureSlide(image: image)
            }
        case .settings:
            showingSettings = true
        case .study:
            if let first {
                open(first.id)
                // 한 바퀴를 돌던 중처럼 앞 장표들에 표시를 남긴다 → '다시 볼 것' 칸이 보인다.
                for (index, slide) in first.slides.prefix(3).enumerated() {
                    store.setStudyMark(index == 1 ? .review : .known, slideID: slide.id, presentationID: first.id)
                }
                demoStudyID = first.id
            }
        case .demo:
            isGridView = true
            if let first, first.slides.count > 1 {
                path.append(first.id)
                path.append(SlideRoute(presentationID: first.id, slideID: first.slides[1].id))
            }
            DemoMode.start()
        case .share:
            isGridView = true
            let model = ShareModel()
            model.onCancel = { demoShareModel = nil }
            model.onFinish = { demoShareModel = nil }
            demoShareModel = model
            let providers = DemoMode.shareDemoPhotos.compactMap { NSItemProvider(contentsOf: $0) }
            Task { await model.load(providers) }
        }
    }

    /// 장표를 찍는 내내 녹음한 것처럼 녹음 하나를 붙이고, 장표마다 그때 한 말과 요약을 넣는다.
    private func applyDemoNotes(_ notes: DemoMode.Notes, to presentation: Presentation) {
        guard let start = presentation.slides.map(\.createdAt).min(),
              let end = presentation.slides.map(\.createdAt).max() else { return }
        if !presentation.allRecordings.contains(where: { $0.id == DemoMode.recordingID }) {
            let recording = Recording(id: DemoMode.recordingID, startedAt: start.addingTimeInterval(-30),
                                      duration: end.timeIntervalSince(start) + 90, file: "demo.m4a")
            store.addRecording(recording, to: presentation.id)
        }
        if let spoken = notes.spoken {
            let segments = spoken.compactMap { key, text -> TranscriptSegment? in
                guard let index = Int(key), index < presentation.slides.count else { return nil }
                let offset = presentation.slides[index].createdAt.timeIntervalSince(start) + 30
                return TranscriptSegment(start: offset + 2, end: offset + 40, text: text)
            }
            store.setTranscript(segments.sorted { $0.start < $1.start }, locale: Transcriber.defaultLanguage,
                                recordingID: DemoMode.recordingID, presentationID: presentation.id)
        }
        if let summary = notes.summary {
            store.setSummary(PresentationSummary(overview: summary.overview, keyPoints: summary.points,
                                                 keywords: summary.keywords, generatedAt: Date()),
                             presentationID: presentation.id)
        }
    }
    #endif

    // MARK: - 바로 촬영

    /// 카메라를 띄운다. 최근 발표의 마지막 촬영이 5분 이내면 그 발표에 이어 붙이고,
    /// 아니면 새 발표를 만든다.
    private func openCamera() {
        // Mac · Vision Pro 는 찍지 않는다. 앱을 열 때 · 딥링크로 와도 목록 그대로 둔다.
        guard Capture.isAvailable, !showingCamera else { return }   // 이미 촬영 중이면(딥링크 중복 등) 무시
        cameraCaptured = false
        cameraOverLimit = false
        // 예시 발표에는 이어 붙이지 않는다 — 직접 담은 발표만 본다.
        let recent = store.ownPresentations.first
        if let recent,
           let lastTime = recent.slides.last?.createdAt,
           Date().timeIntervalSince(lastTime) < Self.groupingWindow {
            cameraPresentationID = recent.id
            cameraCreatedNew = false
        } else if let recent,
                  !purchases.canAddPresentation(having: store.ownPresentations.count) {
            // 무료 발표를 다 채웠다. 강의 중 흐름을 끊지 않게 촬영은 막지 않고, 가장 최근 발표에 이어 담는다.
            // 다 찍고 나오면 새 발표로 묶으려면 Plus 가 필요하다고 알린다(→ cameraFinished).
            cameraPresentationID = recent.id
            cameraCreatedNew = false
            cameraOverLimit = true
        } else {
            // 아직 목록에 올리지 않는다. 한 장도 안 찍고 닫으면 목록에 흔적이 남지 않도록.
            // 지금 캘린더 일정이 있으면 그 이름으로(설정에서 켰을 때만).
            let presentation = store.beginDraftPresentation(title: CalendarNaming.currentEventTitle() ?? Store.defaultTitle())
            cameraPresentationID = presentation.id
            cameraCreatedNew = true
        }
        showingCamera = true
    }

    /// 카메라 위 "이어 찍기" — 새 발표 초안을 버리고 찍던 발표 뒤에 붙인다. 카메라는 닫지 않는다.
    private func continueCapture(_ id: UUID) {
        guard let draft = cameraPresentationID, cameraCreatedNew else { return }
        store.discardDraft(draft)
        cameraPresentationID = id
        cameraCreatedNew = false
    }

    /// 촬영을 마치면 처리한다.
    /// - 촬영이 있었으면(처리 중이라 아직 슬라이드가 안 보여도) 초안을 목록에 올리고 그 발표로 이동한다.
    ///   목록에 올리는 것과 화면 이동이 같은 갱신에 일어나므로 "0장" 행이 보이지 않는다.
    /// - 새로 만든 발표인데 한 장도 안 찍었으면 초안을 그냥 버린다(목록에 올린 적이 없다).
    /// - 기존 발표에 이어 찍으려다 안 찍었으면 그냥 목록으로 돌아간다(기존 장표는 보존).
    private func cameraFinished() {
        guard let id = cameraPresentationID else { return }
        cameraPresentationID = nil
        if cameraCaptured {
            store.promoteDraft(id)
            open(id)
            // 찍고 나온 것을 남긴다 — 장표가 아직 처리 중일 수 있어 숫자는 잠깐 뒤에 센다.
            UsageLog.event("capture")
            // 핵심 행동 — 장표를 찍었다(허브 '새로 온 사람이 남나'). 하루 한 번만 나간다.
            LeeoAnalyticsCenter.track(.coreAction("capture"))
            Task {
                try? await Task.sleep(for: .seconds(5))
                UsageLog.snapshot(store, now: true)
            }
            if cameraOverLimit {
                showingSavedToRecentPaywall = true
            } else {
                offerAfterFirstCapture(id)
            }
        } else if cameraCreatedNew {
            store.discardDraft(id)
        }
    }

    /// 장표를 찍고 나온 무료 칸 사람에게 평생 한 번, 그 장표로 또렷하게 보정을 보여 준다(이미 쓰던 사람은 다음 촬영 뒤).
    /// 쓸모를 막 느낀 자리라 사려는 마음이 가장 큰 때다. 찍은 장표를 잠깐 본 뒤에 뜨고, 닫으면 다시 뜨지 않는다.
    /// 안내에서 해 본 예시 장표는 세지 않는다 — 자기 장표를 찍은 뒤라야 한다.
    private func offerAfterFirstCapture(_ id: UUID) {
        guard !firstCapturePaywallShown, purchases.isKnown, purchases.tier == .free else { return }
        firstCapturePaywallShown = true
        Task {
            // 장표 처리가 끝나고 찍은 것이 화면에 보일 때까지.
            try? await Task.sleep(for: .seconds(3))
            guard let slide = store.presentation(id)?.slides.first,
                  let image = UIImage(contentsOfFile: store.imageURL(slide.correctedFile).path),
                  !showingCamera, paywallFeature == nil, !showingSavedToRecentPaywall else { return }
            firstCaptureSlide = FirstCaptureSlide(image: image)
        }
    }

    private func row(_ presentation: Presentation) -> some View {
        HStack(spacing: 12) {
            SlideThumb(image: coverImage(presentation), placeholderIcon: "rectangle.on.rectangle.angled")
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            .leeoBurst(trigger: favoriteBursts[presentation.id, default: 0], symbol: "star.fill", color: .yellow)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if presentation.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("즐겨찾기")
                    }
                    Text(presentation.title)
                        .font(.headline)
                }
                Text("\(Self.dateString(presentation.createdAt)) · 장표 \(presentation.slides.count)장")
                    .font(.body)
                    .foregroundStyle(.secondary)
                tagLineLabel(presentation)
            }
        }
        .padding(.vertical, 2)
    }

    /// 길게 눌러 여는 메뉴의 즐겨찾기. 넣는 것은 Pro 기능이고, 빼는 것은 늘 된다.
    private func favoriteButton(_ presentation: Presentation) -> some View {
        let on = presentation.isFavorite
        return Button {
            if on || purchases.allows(.tags) {
                store.setTag(SlideTag.star, on: !on, presentationID: presentation.id)
                if !on { favoriteBursts[presentation.id, default: 0] += 1 }
            } else {
                paywallFeature = .tags
            }
        } label: {
            if on {
                Label("즐겨찾기 해제", systemImage: "star.slash")
            } else {
                Label("즐겨찾기", systemImage: ProFeature.tags.icon("star"))
            }
        }
    }

    /// 길게 눌러 여는 메뉴의 태그 — 발표 자체에 단다.
    private func tagButton(_ presentation: Presentation) -> some View {
        Button {
            taggingID = TaggingID(id: presentation.id)
        } label: {
            Label("태그", systemImage: tagLine(presentation) == nil ? "tag" : "tag.fill")
        }
    }

    /// 발표에 단 태그 한 줄("기말고사 8일 후 · 중요"). 별표는 따로 보이므로 뺀다. 없으면 nil.
    private func tagLine(_ presentation: Presentation) -> String? {
        let tags = (presentation.ownTags ?? []).filter { !SlideTag.same($0, SlideTag.star) }
        guard !tags.isEmpty else { return nil }
        return tags.map { tag in
            store.date(forTag: tag).flatMap { SlideTag.dueLabel($0) }.map { "\(tag) \($0)" } ?? tag
        }.joined(separator: " · ")
    }

    @ViewBuilder
    private func tagLineLabel(_ presentation: Presentation) -> some View {
        if let line = tagLine(presentation) {
            Label {
                Text(verbatim: line)
            } icon: {
                Image(systemName: "tag.fill")
            }
            .font(.body)
            .foregroundStyle(Color.accentColor)
            .lineLimit(1)
        }
    }

    private func delete(at offsets: IndexSet) {
        let ids = offsets.map { store.presentations[$0].id }
        for id in ids {
            store.deletePresentation(id)
        }
    }

    /// 목록 줄마다 그리므로 한 번 만들어 같이 쓴다(DateFormatter 는 만드는 값이 비싸다).
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("yMdEHHmm")
        return formatter
    }()

    private static func dateString(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }
}

/// 첫 촬영 뒤 페이월에 실을 장표 한 장.
private struct FirstCaptureSlide: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: - 아이폰 듀오 결과 쪽

/// 펼친 화면의 결과 쪽 판. 고른 발표의 장표 격자를, 접혔을 때 밀어 넣던 그 화면 그대로 보여 준다.
/// 장표를 누르면 이 판 안에서 장표 화면으로 들어간다.
private struct FoldPresentationPane: View {
    let presentationID: UUID?
    @Binding var path: [SlideRoute]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let presentationID {
                    PresentationDetailView(presentationID: presentationID)
                        .id(presentationID)
                } else {
                    ContentUnavailableView("발표가 없습니다", systemImage: "rectangle.on.rectangle.angled")
                }
            }
            .navigationDestination(for: SlideRoute.self) { route in
                SlideDetailView(presentationID: route.presentationID, slideID: route.slideID)
            }
        }
    }
}

/// 태그를 달 발표 하나(시트에 넘기려고 감싼다).
private struct TaggingID: Identifiable {
    let id: UUID
}
