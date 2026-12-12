import SwiftUI
import UniformTypeIdentifiers
import LeeoKit

/// 슬라이드 상세 화면으로 이동하기 위한 라우트
struct SlideRoute: Hashable {
    let presentationID: UUID
    let slideID: UUID
}

/// 공유 시트에 넘길 파일 래퍼 (한 개)
struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// 공유 시트에 넘길 항목 묶음 (여러 개 — 이미지 여러 장 등)
struct ShareBundle: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// UIActivityViewController 래퍼
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 내보낸 파일을 어디로 보낼지.
enum ExportDestination {
    /// 공유 시트
    case share
    /// 파일 앱의 위치 고르기 — iCloud Drive 와, 설치한 클라우드 앱(OneDrive · Google Drive · WPS 등)의 폴더가 뜬다.
    case files
}

/// 파일 · 클라우드에 저장할 묶음.
struct SaveBundle: Identifiable {
    let id = UUID()
    let urls: [URL]
    /// 저장 화면이 닫히면 지울 임시 파일 · 폴더. 보관함의 원본은 절대 넣지 않는다.
    let temporary: [URL]
    /// 그림 파일을 찾지 못해 빠진 장표 수
    var skipped = 0
}

/// 저장할 위치를 고르는 화면(UIDocumentPickerViewController). 파일은 복사해 넣으므로 원본은 그대로 남는다.
struct FileSaver: UIViewControllerRepresentable {
    let urls: [URL]
    /// 저장했으면 true, 취소했으면 false. 한 번만 불린다.
    var onFinish: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    /// 고르기 화면은 저장 · 취소 뒤 스스로 닫히지만, 그것을 감싼 시트의 바인딩은 그대로 남아
    /// (특히 Mac) 빈 시트가 남거나 다시 뜬다. 끝났다는 것을 알려 바인딩을 풀게 한다.
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onFinish: (Bool) -> Void
        private var finished = false

        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(false)
        }

        private func finish(_ saved: Bool) {
            guard !finished else { return }
            finished = true
            onFinish(saved)
        }
    }
}

/// 발표 하나의 장표 그리드 화면.
/// 선택 모드로 장표를 골라 이미지/PDF로 공유하거나 전체를 발표자료(PDF)로 내보낼 수 있습니다.
struct PresentationDetailView: View {

    @EnvironmentObject private var store: Store
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// 장표 칸의 가장 작은 폭. 넓은 아이패드에서는 글자가 읽히게 크게 둔다.
    private var thumbMin: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad && sizeClass == .regular ? 220 : 110
    }
    @ObservedObject private var purchases = PurchaseManager.shared
    /// 잠긴 내보내기(PDF 두 장 · 네 장씩, PowerPoint · Keynote · Markdown)를 고르면 그 기능의 페이월.
    @State private var paywallFeature: ProFeature?

    let presentationID: UUID

    /// 새 디자인(밀착 인화지) 미리 써 보기. 기본 꺼짐 — 꺼져 있으면 지금 화면 그대로다 (→ ContactSheet.swift).
    @AppStorage(Contact.switchKey) private var newDesign = false

    /// 고른 태그. 그 태그를 단 장표만 보인다(nil = 전체).
    @State private var tagFilter: String?
    @State private var showingCamera = false
    /// 잘못 찍은 장표를 그 자리에서 다시 찍는다.
    @State private var retakeTarget: RetakeTarget?
    @State private var showingStudy = false
    @State private var showingNotes = false
    @State private var showingDuplicates = false
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var shareBundle: ShareBundle?
    /// 파일 · 클라우드에 저장할 파일들
    @State private var saveBundle: SaveBundle?
    /// 지금 저장 화면에 넘긴 묶음 — 시트가 닫힐 때 임시 파일을 지우고 결과를 알리려고 따로 쥔다.
    @State private var pendingSave: SaveBundle?
    @State private var saveSucceeded = false
    /// 저장은 했지만 그림 파일을 찾지 못해 빠진 장표 수
    @State private var skippedOnSave: Int?

    /// 날짜를 걸려고 고른 태그
    @State private var datingTag: DatingTag?

    // 이름 변경
    @State private var showingRenameAlert = false
    @State private var renameText = ""

    // 선택 모드
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showingDeleteConfirm = false

    // 드래그 재배열
    @State private var draggingSlide: Slide?

    // 사진 가져오기
    @State private var showingPhotoImport = false
    @State private var importProgress: (done: Int, total: Int)?

    private var presentation: Presentation? {
        store.presentation(presentationID)
    }

    var body: some View {
        Group {
            if let presentation {
                if presentation.slides.isEmpty {
                    emptyState
                } else {
                    roll(grid(presentation), presentation)
                }
            } else {
                Color.clear
            }
        }
        .overlay { importOverlay }
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .paywall(for: $paywallFeature)
        .sheet(item: $datingTag) { tag in
            TagDateSheet(tag: tag.name, date: store.date(forTag: tag.name) ?? .now) {
                store.setDate($0, forTag: tag.name)
            }
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCaptureView(presentationID: presentationID)
                // 아이폰 듀오를 펴면 카메라는 고르는 쪽 판에만 선다.
                .foldConfined()
        }
        .fullScreenCover(item: $retakeTarget) { target in
            CameraCaptureView(presentationID: presentationID, retake: target)
                .foldConfined()
        }
        #endif
        .sheet(isPresented: $showingPhotoImport) {
            PhotoImportPicker { providers in
                importPhotos(providers)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $shareBundle) { bundle in
            ShareSheet(items: bundle.items)
        }
        .sheet(item: $saveBundle, onDismiss: saveSheetDismissed) { bundle in
            FileSaver(urls: bundle.urls) { saved in
                saveSucceeded = saved
                saveBundle = nil
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingDuplicates) {
            DuplicateSlidesView(presentationID: presentationID)
        }
        .sheet(isPresented: $showingNotes) {
            PresentationNotesView(presentationID: presentationID)
        }
        .fullScreenCover(isPresented: $showingStudy) {
            // Mac(Catalyst)의 전체 화면 덮개는 환경 객체를 넘겨받지 못해 앱이 꺼진다 — 직접 건넨다.
            StudyView(presentationID: presentationID)
                .environmentObject(store)
                .environmentObject(purchases)
        }
        .alert("내보내지 못했어요", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .alert("일부 장표는 빼고 저장했어요", isPresented: Binding(get: { skippedOnSave != nil }, set: { if !$0 { skippedOnSave = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("장표 \(skippedOnSave ?? 0)장은 그림 파일을 찾지 못해 넣지 못했어요.")
        }
        .navigationDestination(for: SlideRoute.self) { route in
            SlideDetailView(presentationID: route.presentationID, slideID: route.slideID)
        }
        .confirmationDialog(
            "선택한 \(selectedIDs.count)장을 삭제할까요?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("삭제", role: .destructive) { deleteSelected() }
            Button("취소", role: .cancel) {}
        }
        .alert("발표 제목 수정", isPresented: $showingRenameAlert) {
            TextField("발표 제목", text: $renameText)
            Button("저장") {
                store.renamePresentation(presentationID, to: renameText)
            }
            Button("취소", role: .cancel) {}
        }
    }

    private func startRename() {
        renameText = presentation?.title ?? ""
        showingRenameAlert = true
    }

    // MARK: - 빈 화면 / 가져오기

    private var emptyState: some View {
        ContentUnavailableView {
            Label("장표가 없습니다", systemImage: "camera.viewfinder")
        } actions: {
            if Capture.isAvailable {
                Button {
                    showingCamera = true
                } label: {
                    Label("촬영하기", systemImage: "camera.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            Button {
                showingPhotoImport = true
            } label: {
                Label("사진에서 가져오기", systemImage: "photo.on.rectangle")
            }
        }
    }

    @ViewBuilder
    private var importOverlay: some View {
        if let importProgress {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView(value: Double(importProgress.done), total: Double(max(importProgress.total, 1)))
                        .progressViewStyle(.circular)
                    Text("사진 가져오는 중 \(importProgress.done)/\(importProgress.total)")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            .transition(.opacity)
        }
    }

    private func importPhotos(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else { return }
        Task {
            await store.importImages(providers, to: presentationID) { done, total in
                importProgress = (done, total)
            }
            importProgress = nil
        }
    }

    private var navTitle: String {
        if isSelecting {
            return selectedIDs.isEmpty
                ? String(localized: "장표 선택")
                : String(localized: "\(selectedIDs.count)장 선택")
        }
        // 새 디자인은 제목을 인화지 위에 크게 적는다.
        return newDesign ? "" : presentation?.title ?? ""
    }

    // MARK: - 툴바

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("취소", systemImage: "xmark") { exitSelection() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(allSelected ? "선택 해제" : "모두",
                       systemImage: allSelected ? "circle" : "checkmark.circle") { toggleSelectAll() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                shareMenu(label: Image(systemName: "square.and.arrow.up"))
                    .disabled(selectedIDs.isEmpty || isExporting)
                    .accessibilityLabel("이미지 공유")
            }
            ToolbarItem(placement: .bottomBar) {
                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Label("삭제", systemImage: "trash")
                }
                .disabled(selectedIDs.isEmpty)
            }
        } else if newDesign {
            // 새 디자인: 공부하기 · 이어 찍기는 아래 단추로 내려가고, 나머지는 모두 ⋯ 안에 있다.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingNotes = true
                    } label: {
                        Label("발표 노트", systemImage: hasNotes ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                    }
                    moreMenuItems
                } label: {
                    if isExporting {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis")
                    }
                }
                .disabled(isExporting)
                .accessibilityLabel("더 보기")
            }
        } else {
            // 위에는 제목과 찍기 · 더 보기만 둔다. 아이콘이 넷이면 제목이 밀려나 어느 발표인지 알 수 없다.
            // 공부하기 · 발표 노트는 더 보기 맨 위에 있다.
            if Capture.isAvailable {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingCamera = true
                    } label: {
                        Image(systemName: "camera.fill")
                    }
                    .accessibilityLabel("촬영하기")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    // 이 발표로 하는 일 — 아이콘만으로는 무엇인지 알 수 없어 이름과 한 줄 설명을 같이 적는다.
                    Section {
                        if !(presentation?.slides.isEmpty ?? true) {
                            Button {
                                showingStudy = true
                            } label: {
                                Label("공부하기", systemImage: "graduationcap")
                                Text("카드처럼 넘기며 떠올려 보기")
                            }
                            .keyboardShortcut("l")
                        }
                        Button {
                            showingNotes = true
                        } label: {
                            Label("발표 노트", systemImage: hasNotes ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                            Text("요약 · 녹음 · 받아쓴 글")
                        }
                    }
                    moreMenuItems
                } label: {
                    if isExporting {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .disabled(isExporting)
                .accessibilityLabel("더 보기")
            }
        }
    }

    /// 더 보기 메뉴의 내용 — 이름 변경 · 가져오기 · 공유와 내보내기 · 선택 · 겹친 장표 정리. 지금 화면과 새 디자인이 같이 쓴다.
    @ViewBuilder
    private var moreMenuItems: some View {
        Button {
            startRename()
        } label: {
            Label("이름 변경", systemImage: "pencil")
        }
        Button {
            showingPhotoImport = true
        } label: {
            Label("사진에서 가져오기", systemImage: "photo.on.rectangle.angled")
        }
        if !(presentation?.slides.isEmpty ?? true) {
            Divider()
            Button {
                shareImages()
            } label: {
                Label("전체 이미지 공유", systemImage: "photo.on.rectangle")
            }
            pdfMenu()
            notesExportButtons()
            saveToFilesMenu()
            Divider()
            Button {
                enterSelection()
            } label: {
                Label("선택", systemImage: "checkmark.circle")
            }
            if (presentation?.slides.count ?? 0) >= 2 {
                Button {
                    showingDuplicates = true
                } label: {
                    Label("겹친 장표 정리", systemImage: "rectangle.on.rectangle.slash")
                }
            }
        }
    }

    /// 공유/내보내기 선택 메뉴 (선택 모드에서 사용)
    private func shareMenu(label: some View) -> some View {
        Menu {
            Button {
                shareImages()
            } label: {
                Label("이미지로 공유 (\(selectedIDs.count)장)", systemImage: "photo.on.rectangle")
            }
            pdfMenu(count: selectedIDs.count)
            notesExportButtons()
            saveToFilesMenu(count: selectedIDs.count)
        } label: {
            if isExporting { ProgressView() } else { label }
        }
    }

    /// 공유 시트를 거치지 않고 저장할 위치부터 고른다 — iCloud Drive 말고 다른 클라우드(OneDrive · Google Drive · WPS 등)에
    /// 두고 싶다는 의견에서. 같은 내보내기를 형식만 골라 파일 앱의 위치 고르기로 보낸다.
    private func saveToFilesMenu(count: Int? = nil) -> some View {
        Menu {
            Button {
                shareImages(to: .files)
            } label: {
                Label("이미지", systemImage: "photo.on.rectangle")
            }
            pdfMenu(count: count, to: .files)
            notesExportButtons(to: .files)
        } label: {
            Label("파일 · 클라우드에 저장", systemImage: "folder")
        }
    }

    /// PDF 레이아웃(한 장/두 장/네 장)을 고르는 하위 메뉴.
    /// - Parameter count: 선택 모드에서 고른 장표 수(메뉴 제목에 붙는다). nil이면 전체.
    private func pdfMenu(count: Int? = nil, to destination: ExportDestination = .share) -> some View {
        Menu {
            ForEach([PDFLayout.one, .two, .four]) { layout in
                Button {
                    exportPDF(layout: layout, to: destination)
                } label: {
                    // 한 장씩은 무료, 두 장 · 네 장씩은 Plus. 잠긴 줄은 자물쇠로 미리 알린다.
                    if layout == .one || purchases.allows(.pdfLayouts) {
                        Text(layout.label)
                    } else {
                        Label(layout.label, systemImage: "lock.fill")
                    }
                }
            }
        } label: {
            if let count {
                Label("PDF로 내보내기 (\(count)장)", systemImage: "doc.richtext")
            } else {
                Label("PDF로 내보내기", systemImage: "doc.richtext")
            }
        }
    }

    /// 녹음이나 요약이 있으면 노트 버튼을 채워 보여 준다.
    private var hasNotes: Bool {
        guard let presentation else { return false }
        return presentation.summary != nil || !presentation.allRecordings.isEmpty
    }

    /// Markdown·PowerPoint·Keynote 내보내기 버튼
    @ViewBuilder
    private func notesExportButtons(to destination: ExportDestination = .share) -> some View {
        Button {
            exportNotes(.markdown, to: destination)
        } label: {
            Label("Markdown으로 내보내기 (Notion·Obsidian)", systemImage: ProFeature.notesExport.icon("doc.plaintext"))
        }
        Button {
            exportNotes(.pptx, to: destination)
        } label: {
            Label("PowerPoint로 내보내기", systemImage: ProFeature.notesExport.icon("rectangle.on.rectangle"))
        }
        Button {
            exportNotes(.keynote, to: destination)
        } label: {
            Label("Keynote로 내보내기", systemImage: ProFeature.notesExport.icon("play.rectangle"))
        }
    }

    // MARK: - 그리드

    private func grid(_ presentation: Presentation) -> some View {
        ScrollView {
            if newDesign { rollHeader(presentation) }
            // 응원 부탁 — 장표를 꽤 담아 온 Pro 에게만, 드물게(촬영을 마치고 돌아온 자리)
            if !isSelecting && purchases.tier == .pro {
                LeeoTipAskSlot<SlideSnapSpec>(tipJar: SlideSnapTip.tipJar,
                                              reached: SlideSnapTipMoments.reachedNow(in: store.presentations))
                    .padding([.horizontal, .top])
            }
            let tags = presentation.tags
            // 고른 태그를 모두 떼면 전체로 돌아간다.
            let filter = tagFilter.flatMap { picked in tags.first { SlideTag.same($0, picked) } }
            if !tags.isEmpty { tagBar(tags, picked: filter, in: presentation) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbMin), spacing: 10)], spacing: newDesign ? 14 : 10) {
                // 번호는 모아 볼 때도 발표 안의 원래 번호다.
                ForEach(Array(presentation.slides.enumerated()).filter { filter == nil || $0.element.hasTag(filter!) },
                        id: \.element.id) { index, slide in
                    if isSelecting {
                        Button {
                            toggleSelect(slide.id)
                        } label: {
                            thumbnail(slide, number: index + 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedIDs.contains(slide.id) ? .isSelected : [])
                    } else {
                        NavigationLink(value: SlideRoute(presentationID: presentationID, slideID: slide.id)) {
                            thumbnail(slide, number: index + 1)
                        }
                        .buttonStyle(.plain)
                        .opacity(draggingSlide?.id == slide.id ? 0.3 : 1)
                        .onDrag {
                            draggingSlide = slide
                            return NSItemProvider(object: slide.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: SlideReorderDropDelegate(
                                item: slide,
                                dragging: $draggingSlide,
                                presentationID: presentationID,
                                store: store
                            )
                        )
                        // 끌어서 순서 바꾸기의 대안(VoiceOver·음성 명령)
                        .accessibilityAction(named: "앞으로 옮기기") {
                            moveSlide(at: index, by: -1, in: presentation)
                        }
                        .accessibilityAction(named: "뒤로 옮기기") {
                            moveSlide(at: index, by: 1, in: presentation)
                        }
                        .contextMenu {
                            starButton(slide)
                            Button {
                                shareBundle = ShareBundle(items: [store.imageURL(store.displayFile(for: slide))])
                            } label: {
                                Label("이미지 공유", systemImage: "square.and.arrow.up")
                            }
                            if Capture.isAvailable {
                                Button {
                                    retakeTarget = RetakeTarget(id: slide.id, number: index + 1)
                                } label: {
                                    Label("다시 찍기", systemImage: "arrow.triangle.2.circlepath.camera")
                                }
                            }
                            Button(role: .destructive) {
                                store.deleteSlide(slide.id, from: presentationID)
                            } label: {
                                Label("삭제", systemImage: "trash")
                            }
                        }
                    }
                }
                if !newDesign && !isSelecting && filter == nil {
                    emptySlots(after: presentation.slides.count)
                }
            }
            .padding()
        }
    }

    /// 장표가 몇 장뿐이면 화면이 휑하다. 다음 장표가 들어갈 자리를 점선 칸으로 보여 준다.
    /// 첫 칸은 누르면 바로 이어 찍는다(찍지 못하는 기기에서는 사진에서 가져온다).
    @ViewBuilder
    private func emptySlots(after count: Int) -> some View {
        ForEach(0..<max(Self.filledSlots - count, 0), id: \.self) { slot in
            let shape = RoundedRectangle(cornerRadius: 8)
            // 옅은 바탕을 깔고 점선을 굵게 — 선만 있을 때는 어두운 화면에서 보이지 않았다.
            let outline = shape
                .fill(Color(.secondarySystemFill))
                .overlay(shape.strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: 90)
            if slot == 0 {
                Button {
                    if Capture.isAvailable { showingCamera = true } else { showingPhotoImport = true }
                } label: {
                    outline
                        .overlay {
                            Image(systemName: Capture.isAvailable ? "camera.fill" : "photo.on.rectangle.angled")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                        }
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Capture.isAvailable ? Text("촬영하기") : Text("사진에서 가져오기"))
            } else {
                outline
                    .accessibilityHidden(true)
            }
        }
    }

    /// 장표를 길게 눌러 여는 메뉴의 즐겨찾기. 다는 것은 Pro 기능이고, 떼는 것은 늘 된다.
    private func starButton(_ slide: Slide) -> some View {
        let on = slide.hasTag(SlideTag.star)
        return Button {
            if on || purchases.allows(.tags) {
                store.setTag(SlideTag.star, on: !on, slideID: slide.id, presentationID: presentationID)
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

    /// 빈 자리까지 합쳐 이만큼은 칸이 보이게 한다.
    private static let filledSlots = 6

    /// 이 발표에서 쓴 태그 한 줄. 누르면 그 태그를 단 장표만 모아 본다.
    private func tagBar(_ tags: [String], picked: String?, in presentation: Presentation) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tagChip(Text("전체"), count: presentation.slides.count, selected: picked == nil) {
                    tagFilter = nil
                }
                ForEach(tags, id: \.self) { tag in
                    let due = store.date(forTag: tag)
                    tagChip(Text(verbatim: tag), count: presentation.slides.filter { $0.hasTag(tag) }.count,
                            selected: picked == tag, due: due) {
                        tagFilter = picked == tag ? nil : tag
                    }
                    // 길게 눌러 날짜를 건다 — "기말고사" 를 12월 20일까지.
                    .contextMenu {
                        Button {
                            if purchases.allows(.tags) { datingTag = DatingTag(name: tag) } else { paywallFeature = .tags }
                        } label: {
                            Label("날짜 정하기", systemImage: ProFeature.tags.icon("calendar"))
                        }
                        if due != nil {
                            Button(role: .destructive) {
                                store.setDate(nil, forTag: tag)
                            } label: {
                                Label("날짜 지우기", systemImage: "calendar.badge.minus")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
        }
        .padding(.top, 10)
    }

    /// - Parameter due: 태그에 건 날짜. 남은 날을 옆에 적고, 지났으면 흐리게 둔다.
    private func tagChip(_ title: Text, count: Int, selected: Bool, due: Date? = nil,
                         action: @escaping () -> Void) -> some View {
        let left = due.flatMap { SlideTag.dueLabel($0) }
        let fill: Color = newDesign ? Contact.green : .accentColor
        let onFill: Color = newDesign ? Contact.onGreen : .white
        let ink: Color = newDesign ? Contact.paper : .primary
        return Button(action: action) {
            (title + Text(verbatim: " \(count)") + Text(verbatim: left.map { " · \($0)" } ?? ""))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? onFill : ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? fill : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : (newDesign ? Contact.line : Color(.separator)), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(due != nil && left == nil && !selected ? 0.45 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 장표를 한 칸 앞(-1)이나 뒤(+1)로 옮긴다.
    private func moveSlide(at index: Int, by step: Int, in presentation: Presentation) {
        let slides = presentation.slides
        let target = index + step
        guard slides.indices.contains(index), slides.indices.contains(target) else { return }
        // moveSlide(before:)는 대상 앞에 끼워 넣으므로, 뒤로 갈 땐 두 칸 뒤 장표 앞(없으면 맨 끝)에 넣는다.
        if step < 0 {
            store.moveSlide(slides[index].id, before: slides[target].id, in: presentationID)
        } else if slides.indices.contains(index + 2) {
            store.moveSlide(slides[index].id, before: slides[index + 2].id, in: presentationID)
        } else {
            store.moveSlides(in: presentationID, fromOffsets: IndexSet(integer: index), toOffset: slides.count)
        }
    }

    // MARK: - 새 디자인: 한 통의 밀착 인화지 (→ ContactSheet.swift)

    /// 검은 바탕과, 아래의 "공부하기 · 남은 N장" 하나 + 이어 찍기.
    @ViewBuilder
    private func roll(_ base: some View, _ presentation: Presentation) -> some View {
        if newDesign {
            base
                .background(Contact.ink.ignoresSafeArea())
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isSelecting {
                        let remaining = presentation.slides.filter { $0.studyMark != .known }.count
                        HStack(spacing: 8) {
                            Button {
                                showingStudy = true
                            } label: {
                                if remaining > 0 {
                                    Text("공부하기 · 남은 \(remaining)장")
                                } else {
                                    Text("공부하기")
                                }
                            }
                            .buttonStyle(ContactFillButtonStyle())
                            .keyboardShortcut("l")
                            if Capture.isAvailable {
                                Button {
                                    showingCamera = true
                                } label: {
                                    Image(systemName: "camera.fill")
                                        .frame(minWidth: 28)
                                }
                                .buttonStyle(ContactOutlineButtonStyle(fills: false))
                                .accessibilityLabel("촬영하기")
                            }
                        }
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(Contact.ink)
                    }
                }
        } else {
            base
        }
    }

    /// 제목과, 필름 가장자리 글자처럼 적은 날짜 · 장 수 · 아는 장 수.
    private func rollHeader(_ presentation: Presentation) -> some View {
        let known = presentation.slides.filter { $0.studyMark == .known }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(presentation.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(Contact.paper)
                .accessibilityAddTraits(.isHeader)
            (Text(verbatim: Contact.date(presentation.createdAt, time: false) + " · ")
             + Text("\(presentation.slides.count)장")
             + (known > 0 ? Text(verbatim: " · ") + Text("알았어요 \(known)장") : Text(verbatim: "")))
                .font(Contact.mono(.caption))
                .foregroundStyle(Contact.film)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.top, 4)
    }

    /// 번호 붙은 인화지 한 칸. 표시(메모 · 인식 못 함 · 고르기)는 지금 화면과 같은 뜻이다.
    private func contactThumbnail(_ slide: Slide, number: Int) -> some View {
        let selected = selectedIDs.contains(slide.id)
        return ContactFrame(image: store.loadImage(slide.thumbFile), number: number,
                            known: slide.studyMark == .known, selected: selected) {
            ZStack {
                SlideMarks(slide: slide)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                if slide.corners == nil && !isSelecting {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Contact.paper)
                        .padding(4)
                        .background(Contact.ink.opacity(0.75), in: Circle())
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityLabel("장표를 인식하지 못해 원본 그대로예요. 모서리 조정에서 직접 지정할 수 있어요.")
                }
                if isSelecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Contact.green : Contact.paper)
                        .background(Circle().fill(Contact.ink.opacity(0.6)))
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityHidden(true)
                }
            }
        }
        .opacity(isSelecting && !selected ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func thumbnail(_ slide: Slide, number: Int) -> some View {
        if newDesign {
            contactThumbnail(slide, number: number)
        } else {
            legacyThumbnail(slide, number: number)
        }
    }

    /// 지금 화면의 장표 칸.
    private func legacyThumbnail(_ slide: Slide, number: Int) -> some View {
        let selected = selectedIDs.contains(slide.id)
        return ZStack(alignment: .bottomTrailing) {
            SlideThumb(image: store.loadImage(slide.thumbFile))
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor : Color(.separator), lineWidth: selected ? 2.5 : 0.5)
            )
            .opacity(isSelecting && !selected ? 0.6 : 1)
            .accessibilityHidden(true)

            Text("\(number)")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.black.opacity(0.6), in: Capsule())
                .padding(5)
                .accessibilityLabel(Text("장표 \(number)"))

            SlideMarks(slide: slide)
                .padding(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)

            // 모서리 탐지 실패 → 보정 없이 원본 그대로인 장표 표시
            if slide.corners == nil && !isSelecting {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(4)
                    .background(.black.opacity(0.5), in: Circle())
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityLabel("장표를 인식하지 못해 원본 그대로예요. 모서리 조정에서 직접 지정할 수 있어요.")
            }

            if isSelecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : .white)
                    .background(Circle().fill(.black.opacity(0.35)))
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityHidden(true)
            }
        }
        // VoiceOver: "장표 3, 메모 있음, 장표를 인식하지 못해…" 처럼 한 번에 읽는다.
        .accessibilityElement(children: .combine)
    }

    // MARK: - 선택

    private var allSelected: Bool {
        guard let presentation, !presentation.slides.isEmpty else { return false }
        return selectedIDs.count == presentation.slides.count
    }

    private func enterSelection() {
        selectedIDs = []
        isSelecting = true
    }

    private func exitSelection() {
        isSelecting = false
        selectedIDs = []
    }

    private func toggleSelect(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func toggleSelectAll() {
        guard let presentation else { return }
        if allSelected {
            selectedIDs = []
        } else {
            selectedIDs = Set(presentation.slides.map { $0.id })
        }
    }

    private func deleteSelected() {
        store.deleteSlides(selectedIDs, from: presentationID)
        exitSelection()
    }

    // MARK: - 공유 / 내보내기

    /// 공유 대상 장표: 선택 모드면 선택된 것, 아니면 전체.
    private func targetSlides() -> [Slide] {
        guard let presentation else { return [] }
        if isSelecting && !selectedIDs.isEmpty {
            return presentation.slides.filter { selectedIDs.contains($0.id) }
        }
        return presentation.slides
    }

    private func shareImages(to destination: ExportDestination = .share) {
        let urls = targetSlides().map { store.imageURL(store.displayFile(for: $0)) }
        guard !urls.isEmpty else { return }
        guard destination == .files, let presentation else {
            shareBundle = ShareBundle(items: urls)
            return
        }
        // 보관함 안의 파일 이름은 뜻 없는 식별자라, 폴더에 넣을 때는 "발표 제목 01" 처럼 읽히는 이름으로 복사해 준다.
        let title = presentation.title
        isExporting = true
        Task {
            let named = await Task.detached(priority: .userInitiated) {
                Self.namedCopies(of: urls, title: title)
            }.value
            isExporting = false
            guard !named.urls.isEmpty else {
                // 모든 장표의 그림 파일이 없다 — 빈 저장 화면을 띄우지 않고 알린다.
                named.temporary.forEach { try? FileManager.default.removeItem(at: $0) }
                exportError = String(localized: "저장할 그림 파일을 찾지 못했어요.")
                return
            }
            presentSaver(named)
        }
    }

    /// 장표 그림을 임시 폴더에 "제목 01.jpg" 꼴로 복사한다.
    /// 복사하지 못한 그림은 원래 파일 그대로 넘기고(이름만 식별자), 원래 파일도 없는 장표는 빼고 그 수를 센다.
    nonisolated private static func namedCopies(of urls: [URL], title: String) -> SaveBundle {
        let fm = FileManager.default
        let base = ExportFileName.base(title)
        // 내보낼 때마다 새 폴더 — 앞선 저장이 아직 끝나지 않았어도 서로 지우지 않는다.
        let folder = fm.temporaryDirectory
            .appendingPathComponent("save-images", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folderReady: Bool
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            folderReady = true
        } catch {
            folderReady = false
        }
        let digits = max(2, String(urls.count).count)
        var result: [URL] = []
        var skipped = 0
        for (index, url) in urls.enumerated() {
            guard fm.fileExists(atPath: url.path) else {
                skipped += 1
                continue
            }
            guard folderReady else {
                result.append(url)
                continue
            }
            let number = String(format: "%0\(digits)ld", index + 1)
            let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
            let copy = folder.appendingPathComponent("\(base) \(number).\(ext)")
            do {
                try fm.copyItem(at: url, to: copy)
                result.append(copy)
            } catch {
                result.append(url)
            }
        }
        return SaveBundle(urls: result, temporary: folderReady ? [folder] : [], skipped: skipped)
    }

    /// 만든 파일을 고른 곳으로 — 공유 시트 또는 저장할 위치 고르기.
    /// `urls` 는 내보내기가 임시 폴더에 새로 만든 파일이어야 한다(저장 화면이 닫히면 지운다).
    fileprivate func deliver(_ urls: [URL], to destination: ExportDestination) {
        guard !urls.isEmpty else { return }
        switch destination {
        case .share: shareBundle = ShareBundle(items: urls)
        case .files: presentSaver(SaveBundle(urls: urls, temporary: urls))
        }
    }

    private func presentSaver(_ bundle: SaveBundle) {
        saveSucceeded = false
        pendingSave = bundle
        saveBundle = bundle
    }

    /// 저장 화면이 어떻게 닫혔든(저장 · 취소 · 아래로 쓸어 닫기) 임시 파일을 지우고, 저장했으면 가볍게 알린다.
    private func saveSheetDismissed() {
        guard let bundle = pendingSave else { return }
        pendingSave = nil
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        for url in bundle.temporary where url.standardizedFileURL.path.hasPrefix(tmp + "/") {
            try? FileManager.default.removeItem(at: url)
        }
        guard saveSucceeded else { return }
        saveSucceeded = false
        #if !os(visionOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        if bundle.skipped > 0 { skippedOnSave = bundle.skipped }
    }

    private func exportPDF(layout: PDFLayout = .one, to destination: ExportDestination = .share) {
        guard layout == .one || purchases.allows(.pdfLayouts) else {
            paywallFeature = .pdfLayouts
            return
        }
        let slides = targetSlides()
        guard !slides.isEmpty, let presentation else { return }
        let title = presentation.title
        let pages = slides.map { PDFExporter.Page(imageURL: store.imageURL(store.displayFile(for: $0)), memo: $0.memo) }
        isExporting = true

        Task {
            let pdfURL = await Task.detached(priority: .userInitiated) {
                PDFExporter.makePDF(title: title, pages: pages, layout: layout)
            }.value

            isExporting = false
            if let pdfURL {
                deliver([pdfURL], to: destination)
            } else {
                exportError = String(localized: "PDF를 만들지 못했어요. 기기의 저장 공간을 확인하고 다시 해 보세요.")
            }
        }
    }
}

extension PresentationDetailView {
    enum NotesFormat { case markdown, pptx, keynote }

    fileprivate func exportNotes(_ format: NotesFormat, to destination: ExportDestination = .share) {
        guard purchases.allows(.notesExport) else {
            paywallFeature = .notesExport
            return
        }
        guard let presentation else { return }
        let ids: Set<UUID>? = isSelecting && !selectedIDs.isEmpty ? selectedIDs : nil
        let slides = NotesExporter.slides(of: presentation, only: ids, store: store)
        guard !slides.isEmpty else { return }
        let title = presentation.title
        let date = presentation.createdAt
        let summary = ids == nil ? presentation.summary : nil
        isExporting = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                Result {
                    switch format {
                    case .markdown:
                        return try NotesExporter.makeMarkdownZip(title: title, date: date, summary: summary, slides: slides)
                    case .pptx:
                        return try NotesExporter.makePPTX(title: title, slides: slides)
                    case .keynote:
                        return try NotesExporter.makeKeynote(title: title, slides: slides)
                    }
                }
            }.value
            isExporting = false
            switch result {
            case .success(let url): deliver([url], to: destination)
            case .failure(let error): exportError = error.localizedDescription
            }
        }
    }
}

/// 그리드에서 장표를 길게 눌러 드래그하면 순서를 바꿉니다.
/// 드래그 중인 장표가 다른 장표 위로 들어오면 그 자리로 실시간 이동합니다.
private struct SlideReorderDropDelegate: DropDelegate {
    let item: Slide
    @Binding var dragging: Slide?
    let presentationID: UUID
    let store: Store

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging.id != item.id else { return }
        MainActor.assumeIsolated {
            store.moveSlide(dragging.id, before: item.id, in: presentationID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - 태그 날짜

private struct DatingTag: Identifiable {
    let name: String
    var id: String { name }
}

/// 태그에 날짜를 거는 달력. 제목이 태그 이름이다.
private struct TagDateSheet: View {
    let tag: String
    @State var date: Date
    let onSave: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DatePicker(selection: $date, displayedComponents: .date) { Text(verbatim: tag) }
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal)
                .navigationTitle(Text(verbatim: tag))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("저장") {
                            onSave(date)
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
