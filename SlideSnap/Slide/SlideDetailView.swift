import SwiftUI
import LeeoKit
import SlideSnapModels

/// 한 발표의 장표들을 좌우로 넘겨 가며 보는 페이지 뷰어.
/// 탭한 장표에서 시작해 스와이프로 앞뒤 장표를 넘겨볼 수 있습니다.
/// 각 장표에서 보정본/원본 전환, 모서리 조정, 공유, 삭제가 가능합니다.
struct SlideDetailView: View {

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    let presentationID: UUID
    let slideID: UUID

    @State private var currentSlideID: UUID
    @State private var showOriginal = false
    @State private var showingAdjust = false
    @State private var showingDeleteConfirm = false
    @State private var shareItem: ShareItem?
    @State private var isEnhancing = false
    @State private var isRotating = false
    @State private var showingTags = false
    /// 별표를 달 때마다 하나씩 올라 장표 위에서 별이 터진다.
    @State private var starBursts = 0
    /// 잘못 찍은 장표를 그 자리에서 다시 찍는다.
    @State private var retakeTarget: RetakeTarget?

    @StateObject private var playback = AudioPlayback()
    @ObservedObject private var purchases = PurchaseManager.shared
    /// 또렷하게 보정은 Plus 기능이다. 이미 켠 보정을 끄는 것은 늘 된다.
    @State private var paywallFeature: ProFeature?
    /// 재생을 따라 장표를 넘기는 중인지(사용자가 넘긴 것과 구분해 되감기 반복을 막는다)
    @State private var autoAdvancing = false
    @State private var showTranscript = true
    @State private var transcriptHeight: CGFloat = 0
    /// 지금 장표의 메모 입력. 입력을 마치거나 장표를 넘길 때 저장한다.
    @State private var memoDraft = ""
    @FocusState private var memoFocused: Bool

    init(presentationID: UUID, slideID: UUID) {
        self.presentationID = presentationID
        self.slideID = slideID
        self._currentSlideID = State(initialValue: slideID)
        #if DEBUG
        // 미리보기 영상: 비스듬히 찍은 원본에서 시작해 보정본으로 넘어간다 (→ DemoMode.timeline)
        if DemoMode.screen == .demo { self._showOriginal = State(initialValue: true) }
        #endif
    }

    private var slides: [Slide] {
        store.presentation(presentationID)?.slides ?? []
    }

    private var currentIndex: Int? {
        slides.firstIndex { $0.id == currentSlideID }
    }

    /// 즐겨찾기 별표. 다는 것은 태그처럼 Pro 기능이고, 떼는 것은 늘 된다.
    @ViewBuilder
    private var starButton: some View {
        if let slide = currentSlide {
            let on = slide.hasTag(SlideTag.star)
            Button {
                if on || purchases.allows(.tags) {
                    store.setTag(SlideTag.star, on: !on, slideID: slide.id, presentationID: presentationID)
                    if !on { starBursts += 1 }
                } else {
                    paywallFeature = .tags
                }
            } label: {
                Image(systemName: on ? "star.fill" : ProFeature.tags.icon("star"))
            }
            .accessibilityLabel("즐겨찾기")
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    private var currentSlide: Slide? {
        slides.first { $0.id == currentSlideID }
    }

    private var presentation: Presentation? {
        store.presentation(presentationID)
    }

    var body: some View {
        Group {
            if slides.isEmpty {
                Color.clear
            } else {
                // 자리가 넉넉하면(iPad · Mac · Vision Pro) 장표 옆에 메모 노트를 펼쳐 두고 공부한다.
                GeometryReader { geo in
                    if geo.size.width >= 760 {
                        HStack(spacing: 0) {
                            viewer(memo: false)
                            Divider()
                            memoNote
                        }
                    } else {
                        viewer(memo: true)
                    }
                }
                .background(Color(.systemBackground))
            }
        }
        .leeoBurst(trigger: starBursts, symbol: "star.fill", color: .yellow)
        .overlay {
            if isEnhancing {
                ZStack {
                    LeeoScrim(dim: 0.25)
                    ProgressView("가독성 보정 중…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            } else if isRotating {
                ZStack {
                    LeeoScrim(dim: 0.25)
                    ProgressView()
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .onChange(of: playback.currentTime) { _, time in
            followPlayback(time)
        }
        .onChange(of: currentSlideID) { oldID, _ in
            saveMemo(for: oldID)
            loadMemo()
            slideChangedDuringPlayback()
        }
        .onChange(of: memoFocused) { _, focused in
            if !focused { saveMemo(for: currentSlideID) }
        }
        // 쓰는 도중 앱을 벗어나도 메모가 남도록 한다.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveMemo(for: currentSlideID) }
        }
        // 쓰는 도중 앱이 죽거나 폰이 꺼져도 남도록, 손을 멈추면 1초 뒤 저장한다.
        .task(id: memoDraft) {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveMemo(for: currentSlideID)
        }
        .onAppear { loadMemo() }
        .onDisappear {
            saveMemo(for: currentSlideID)
            playback.stop()
        }
        .navigationTitle(pageTitle)
        .paywall(for: $paywallFeature)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { starButton }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    moreMenu
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("더 보기")
            }
        }
        .sheet(isPresented: $showingAdjust) {
            if let slide = currentSlide, let original = uprightOriginal(slide) {
                CornerAdjustView(image: original, initialQuad: slide.corners ?? .defaultInset) { newQuad in
                    Task {
                        await store.updateCorners(newQuad, slideID: slide.id, presentationID: presentationID)
                    }
                }
            }
        }
        .sheet(isPresented: $showingTags) {
            SlideTagsView(presentationID: presentationID, slideID: currentSlideID)
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .fullScreenCover(item: $retakeTarget) { target in
            CameraCaptureView(presentationID: presentationID, retake: target)
                .foldConfined()
        }
        #endif
        .confirmationDialog("이 장표를 삭제할까요?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("삭제", role: .destructive) {
                deleteCurrent()
            }
            Button("취소", role: .cancel) {}
        }
    }

    /// 더 보기 메뉴의 내용. 본문이 길어 타입 검사가 버거워지지 않게 따로 둔다.
    @ViewBuilder
    private var moreMenu: some View {
        if let slide = currentSlide {
            Button {
                toggleEnhance(slide)
            } label: {
                Label(slide.isEnhanced ? String(localized: "가독성 보정 끄기") : String(localized: "가독성 보정"),
                      systemImage: slide.isEnhanced ? "wand.and.stars.inverse" : ProFeature.enhance.icon("wand.and.stars"))
            }
        }

        if Capture.isAvailable, let index = currentIndex {
            Button {
                retakeTarget = RetakeTarget(id: currentSlideID, number: index + 1)
            } label: {
                Label("다시 찍기", systemImage: "arrow.triangle.2.circlepath.camera")
            }
        }

        Button {
            showingAdjust = true
        } label: {
            Label("모서리 조정", systemImage: "crop.rotate")
        }

        if let slide = currentSlide {
            Button {
                rotate(slide)
            } label: {
                Label("오른쪽으로 돌리기", systemImage: "rotate.right")
            }
        }

        if let slide = currentSlide {
            let tagged = !(slide.tags ?? []).isEmpty
            Button {
                // 태그 달기는 Pro 기능이다. 이미 단 태그를 보고 떼는 것은 늘 된다.
                if tagged || purchases.allows(.tags) {
                    showingTags = true
                } else {
                    paywallFeature = .tags
                }
            } label: {
                Label("태그", systemImage: tagged ? "tag.fill" : ProFeature.tags.icon("tag"))
            }
        }

        Button {
            if let slide = currentSlide {
                shareItem = ShareItem(url: store.imageURL(store.displayFile(for: slide)))
            }
        } label: {
            Label("이미지 공유", systemImage: "square.and.arrow.up")
        }

        if let headline = slideHeadline {
            Button {
                askInLectureQ(headline)
            } label: {
                Label("질문 노트에 질문 남기기", systemImage: "questionmark.bubble")
            }
        }

        Button(role: .destructive) {
            showingDeleteConfirm = true
        } label: {
            Label("삭제", systemImage: "trash")
        }
    }

    /// 장표 넘기기 · 녹음 · 필름 띠 · 보기 고르기. 좁은 화면은 메모 한 줄도 이 안에 둔다.
    private func viewer(memo: Bool) -> some View {
        VStack(spacing: 0) {
            TabView(selection: $currentSlideID) {
                ForEach(slides) { slide in
                    slideImage(slide)
                        .tag(slide.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            audioPanel

            if memo { memoField }

            filmstrip

            Picker("보기", selection: $showOriginal) {
                Text("보정본").tag(false)
                Text("원본").tag(true)
            }
            .pickerStyle(.segmented)
            .padding()
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: DemoMode.step)) { note in
                if note.object as? String == "corrected" { withAnimation(.easeInOut(duration: 0.5)) { showOriginal = false } }
            }
            #endif
        }
    }

    // MARK: - 메모

    /// 넓은 화면의 메모 노트: 장표를 보면서 길게 적는다. 같은 장표 메모라 검색 · 공부하기 · 내보내기 · iCloud 에 그대로 간다.
    private var memoNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("메모", systemImage: "note.text")
                .font(.headline)
                .foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $memoDraft)
                    .focused($memoFocused)
                    .scrollContentBackground(.hidden)
                if memoDraft.isEmpty {
                    Text("이 장표에 메모 남기기")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .font(.body)
        }
        .padding(16)
        .frame(width: 340)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.secondarySystemBackground))
        #if !os(visionOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("완료", systemImage: "checkmark") { memoFocused = false }
            }
        }
        #endif
    }

    private var memoField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "note.text")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("이 장표에 메모 남기기", text: $memoDraft, axis: .vertical)
                .lineLimit(1...4)
                .focused($memoFocused)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
        #if !os(visionOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("완료", systemImage: "checkmark") { memoFocused = false }
            }
        }
        #endif
    }

    private func loadMemo() {
        memoDraft = currentSlide?.memo ?? ""
    }

    private func saveMemo(for slideID: UUID) {
        store.setMemo(memoDraft, slideID: slideID, presentationID: presentationID)
    }

    // MARK: - 녹음 듣기

    /// 이 장표를 찍던 순간부터 들을 수 있는 재생 막대와, 그때 받아쓴 말.
    @ViewBuilder
    private var audioPanel: some View {
        if let presentation, let slide = currentSlide,
           let (recording, range) = presentation.audioRange(for: slide) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    Button {
                        togglePlay(recording: recording, range: range)
                    } label: {
                        Image(systemName: isPlaying(recording) ? "pause.circle.fill" : "play.circle.fill")
                            .font(.largeTitle)
                    }
                    .accessibilityLabel(isPlaying(recording) ? Text("일시 정지") : Text("이 장표부터 듣기"))

                    Button {
                        playback.skip(by: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                    }
                    .disabled(playback.recordingID != recording.id)
                    .accessibilityLabel("10초 뒤로")

                    Button {
                        playback.skip(by: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                    }
                    .disabled(playback.recordingID != recording.id)
                    .accessibilityLabel("10초 앞으로")

                    Spacer()

                    Text(playback.recordingID == recording.id
                         ? "\(playback.currentTime.clockText) / \(recording.duration.clockText)"
                         : "\(range.lowerBound.clockText) / \(recording.duration.clockText)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .font(.title3)

                // 어디쯤 듣고 있는지 보이고, 끌어서 옮긴다. 틀기 전에는 이 장표를 찍던 자리에 서 있다.
                Slider(
                    value: Binding(
                        get: { playback.recordingID == recording.id ? playback.currentTime : range.lowerBound },
                        set: { time in
                            playback.load(recording, url: store.audioURL(recording.file))
                            playback.seek(to: time)
                        }),
                    in: 0...max(recording.duration, 1)
                )
                .accessibilityLabel("재생 위치")
                .accessibilityValue("\(playback.currentTime.clockText) / \(recording.duration.clockText)")

                if let spoken = presentation.transcriptText(for: slide) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showTranscript.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("이 장표에서 한 말")
                                .font(.footnote.weight(.semibold))
                            Image(systemName: showTranscript ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    if showTranscript {
                        // 짧으면 그 높이만, 길면 110pt 안에서 스크롤한다.
                        ScrollView {
                            transcriptText(spoken)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { transcriptHeight = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(height: min(max(transcriptHeight, 20), 110))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground))
        }
    }

    private func transcriptText(_ spoken: String) -> some View {
        Text(spoken)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private func isPlaying(_ recording: Recording) -> Bool {
        playback.isPlaying && playback.recordingID == recording.id
    }

    private func togglePlay(recording: Recording, range: ClosedRange<TimeInterval>) {
        if isPlaying(recording) {
            playback.pause()
            return
        }
        // 멈춰 둔 곳이 이 장표 구간이면 거기서 이어 듣고, 아니면 이 장표를 찍던 순간부터 듣는다.
        if playback.recordingID == recording.id, range.contains(playback.currentTime) {
            playback.play()
        } else {
            playback.load(recording, url: store.audioURL(recording.file))
            playback.play(from: range.lowerBound)
        }
    }

    /// 재생 위치가 다음 장표 구간으로 넘어가면 화면도 그 장표로 넘긴다.
    private func followPlayback(_ time: TimeInterval) {
        guard playback.isPlaying, let presentation, let recordingID = playback.recordingID,
              let recording = presentation.allRecordings.first(where: { $0.id == recordingID }),
              let slideID = presentation.slideID(at: time, in: recording),
              slideID != currentSlideID else { return }
        autoAdvancing = true
        withAnimation(.easeInOut(duration: 0.25)) { currentSlideID = slideID }
    }

    /// 듣는 중에 사용자가 장표를 넘기면 그 장표를 찍던 순간으로 옮겨 듣는다.
    private func slideChangedDuringPlayback() {
        if autoAdvancing {
            autoAdvancing = false
            return
        }
        guard playback.isPlaying else { return }
        guard let presentation, let slide = currentSlide,
              let (recording, range) = presentation.audioRange(for: slide) else {
            playback.pause()
            return
        }
        playback.load(recording, url: store.audioURL(recording.file))
        playback.play(from: range.lowerBound)
    }

    /// 질문노트로 넘길 글 — 장표에서 읽은 첫 줄(제목), 없으면 내 메모의 첫 줄. 넘길 글이 없으면 줄을 보이지 않는다.
    private var slideHeadline: String? {
        guard let slide = currentSlide else { return nil }
        return [slide.recognizedText, slide.memo]
            .compactMap { $0 }
            .flatMap { $0.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
            .map { String($0.prefix(200)) }
    }

    /// 이 장표를 보다 생긴 궁금증을 질문노트의 새 질문으로 넘긴다
    /// (com.lectureq.lectureq://handoff/question?text=…&lecture=…).
    /// 질문노트는 채워진 입력창만 열고 저장은 사용자가 한다. 앱이 없으면 App Store 를 연다.
    private func askInLectureQ(_ headline: String) {
        var link = URLComponents()
        link.scheme = "com.lectureq.lectureq"
        link.host = "handoff"
        link.path = "/question"
        link.queryItems = [
            URLQueryItem(name: "text", value: headline),
            URLQueryItem(name: "lecture", value: String((presentation?.title ?? "").prefix(80)))
        ]
        guard let url = link.url else { return }
        openURL(url) { accepted in
            if !accepted, let store = URL(string: "https://apps.apple.com/app/id6794597095") {
                openURL(store)
            }
        }
    }

    private var pageTitle: String {
        if let index = currentIndex {
            return "\(index + 1) / \(slides.count)"
        }
        return String(localized: "장표")
    }

    /// 사진앱처럼 아래쪽에 작은 썸네일을 나열해 장표 사이를 빠르게 오갑니다.
    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { index, slide in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentSlideID = slide.id
                            }
                        } label: {
                            filmstripThumb(slide, number: index + 1)
                        }
                        .buttonStyle(.plain)
                        .id(slide.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: currentSlideID) { _, newID in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(currentSlideID, anchor: .center)
            }
        }
        .frame(height: 64)
        .background(Color(.secondarySystemBackground))
    }

    private func filmstripThumb(_ slide: Slide, number: Int) -> some View {
        let selected = slide.id == currentSlideID
        return SlideThumb(image: store.loadImage(slide.thumbFile), placeholder: Color(.tertiarySystemBackground))
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2.5)
        )
        .overlay(alignment: .bottomTrailing) {
            if slide.memo != nil { MemoBadge(size: 9) }
        }
        .opacity(selected ? 1 : 0.6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("장표 \(number)"))
        .accessibilityValue(slide.memo != nil ? Text("메모 있음") : Text(""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func slideImage(_ slide: Slide) -> some View {
        Group {
            if let image = showOriginal ? uprightOriginal(slide) : store.loadImage(store.displayFile(for: slide)) {
                ZoomableImage(image: image)
                    .padding(.horizontal, 12)
                    // VoiceOver: 장표 번호와 인식한 글자를 읽어 준다.
                    .accessibilityElement()
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(slideAccessibilityLabel(slide))
            } else {
                ContentUnavailableView("이미지를 불러올 수 없습니다", systemImage: "photo")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func slideAccessibilityLabel(_ slide: Slide) -> Text {
        let number = (slides.firstIndex { $0.id == slide.id } ?? 0) + 1
        let text = slide.recognizedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty
            ? Text("장표 \(number)")
            : Text("장표 \(number)") + Text(verbatim: ", ") + Text("장표 글자: \(text)")
    }

    /// 원본 사진. 파일은 찍힌 그대로이고, 사용자가 돌려 둔 만큼 돌려 세워 보여 준다.
    private func uprightOriginal(_ slide: Slide) -> UIImage? {
        store.loadImage(slide.originalFile)?.turned(quarterTurns: slide.quarterTurns)
    }

    /// 장표를 오른쪽으로 90° 돌린다. 거꾸로 찍힌 장표는 두 번 누른다.
    private func rotate(_ slide: Slide) {
        guard !isRotating else { return }
        isRotating = true
        Task {
            await store.rotateSlide(slide.id, presentationID: presentationID)
            isRotating = false
        }
    }

    /// 가독성 보정을 켜거나 끈다.
    private func toggleEnhance(_ slide: Slide) {
        guard slide.isEnhanced || purchases.allows(.enhance) else {
            paywallFeature = .enhance
            return
        }
        isEnhancing = true
        Task {
            await store.setEnhanced(!slide.isEnhanced, slideID: slide.id, presentationID: presentationID)
            isEnhancing = false
        }
    }

    /// 현재 장표를 삭제하고, 남은 장표가 있으면 인접 장표로 이동한다.
    private func deleteCurrent() {
        guard let index = currentIndex else { return }
        store.deleteSlide(currentSlideID, from: presentationID)

        let remaining = slides
        guard !remaining.isEmpty else {
            dismiss()
            return
        }
        let newIndex = min(index, remaining.count - 1)
        currentSlideID = remaining[newIndex].id
    }
}

/// 메모가 있는 장표 썸네일 구석에 붙는 작은 표시.
struct MemoBadge: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "note.text")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .padding(size * 0.4)
            .background(.black.opacity(0.55), in: Circle())
            .padding(3)
            .accessibilityLabel("메모 있음")
    }
}

/// 태그가 달린 장표 썸네일 구석에 붙는 작은 표시.
struct TagBadge: View {
    let tags: [String]
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "tag.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .padding(size * 0.4)
            .background(.black.opacity(0.55), in: Circle())
            .padding(3)
            .accessibilityLabel(Text("태그: \(tags.joined(separator: ", "))"))
    }
}

/// 즐겨찾기한 장표의 별표.
struct StarBadge: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "star.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.yellow)
            .padding(size * 0.4)
            .background(.black.opacity(0.55), in: Circle())
            .padding(3)
            .accessibilityLabel("즐겨찾기")
    }
}

/// 썸네일 왼쪽 아래의 표시들 — 즐겨찾기 · 메모 · 태그.
struct SlideMarks: View {
    let slide: Slide

    var body: some View {
        let starred = slide.hasTag(SlideTag.star)
        let tags = (slide.tags ?? []).filter { !SlideTag.same($0, SlideTag.star) }
        if slide.memo != nil || starred || !tags.isEmpty {
            HStack(spacing: -4) {
                if starred { StarBadge() }
                if slide.memo != nil { MemoBadge() }
                if !tags.isEmpty { TagBadge(tags: tags) }
            }
        }
    }
}

/// 핀치로 확대/축소하고, 확대 상태에서 드래그로 이동하며, 더블탭으로 확대·복귀하는 이미지.
/// 장표를 다시 볼 때 글씨를 자세히 보기 위한 뷰입니다.
private struct ZoomableImage: View {

    let image: UIImage

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        let magnify = MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.01 { resetPan() }
            }

        let pan = DragGesture()
            .onChanged { value in
                offset = CGSize(width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height)
            }
            .onEnded { _ in lastOffset = offset }

        return Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .offset(offset)
            .gesture(magnify)
            // 확대 중일 때만 드래그로 이동(축소 상태에선 페이지 넘김이 동작하도록 붙이지 않음).
            .applyIf(scale > 1.01) { $0.highPriorityGesture(pan) }
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if scale > 1.01 {
                        scale = 1; lastScale = 1; resetPan()
                    } else {
                        scale = 2.5; lastScale = 2.5
                    }
                }
            }
            .animation(.easeOut(duration: 0.15), value: scale)
    }

    private func resetPan() {
        offset = .zero
        lastOffset = .zero
    }
}

private extension View {
    /// 조건이 참일 때만 변형을 적용한다.
    @ViewBuilder
    func applyIf<T: View>(_ condition: Bool, _ transform: (Self) -> T) -> some View {
        if condition { transform(self) } else { self }
    }
}
