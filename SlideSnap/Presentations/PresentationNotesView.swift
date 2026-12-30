import SwiftUI
import UniformTypeIdentifiers
import SlideSnapModels
import DeckExport

/// 발표 노트 — AI 요약, 녹음 목록, 받아쓰기를 한곳에서 다룬다.
struct PresentationNotesView: View {

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    let presentationID: UUID

    @StateObject private var playback = AudioPlayback()
    @ObservedObject private var purchases = PurchaseManager.shared
    /// 요약 · 받아쓰기는 Pro 기능이다. 이미 만든 요약 · 받아쓴 글 · 녹음은 늘 보고 듣는다.
    @State private var paywallFeature: ProFeature?

    @State private var summarizing = false
    /// 무료 칸 사람도 평생 한 번은 자기 장표로 요약을 받아 본다. 그 한 번을 썼는가(이 기기에서).
    @AppStorage("summary.freeTasteUsed") private var summaryTasteUsed = false
    @State private var summaryProgress: Double = 0
    @State private var transcribingID: UUID?
    @State private var transcribeProgress: Double?
    @State private var errorMessage: String?
    @State private var deletingRecording: Recording?
    @AppStorage("transcribe.language") private var transcribeLanguage = Transcriber.defaultLanguage
    /// 이 기기가 받아쓸 수 있는 언어. 화면이 뜰 때 불러온다.
    @State private var languages: [String] = []
    /// 녹음 파일 · 자막 파일 가져오기
    @State private var importing: ImportKind?
    @State private var shareBundle: ShareBundle?

    private enum ImportKind {
        case audio
        case subtitles(Recording)

        var types: [UTType] {
            switch self {
            case .audio: [.audio]
            case .subtitles: [UTType(filenameExtension: "srt"), UTType(filenameExtension: "vtt"), .plainText].compactMap { $0 }
            }
        }
    }

    private var presentation: Presentation? { store.presentation(presentationID) }

    var body: some View {
        NavigationStack {
            List {
                if let presentation {
                    summarySection(presentation)
                    recordingsSection(presentation)
                }
            }
            .navigationTitle("발표 노트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                }
            }
            .alert("할 수 없어요", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog(
                "이 녹음을 삭제할까요?",
                isPresented: Binding(get: { deletingRecording != nil }, set: { if !$0 { deletingRecording = nil } }),
                titleVisibility: .visible
            ) {
                Button("삭제", role: .destructive) {
                    if let recording = deletingRecording {
                        if playback.recordingID == recording.id { playback.stop() }
                        store.deleteRecording(recording.id, from: presentationID)
                    }
                }
                Button("취소", role: .cancel) {}
            } message: {
                Text("받아쓴 내용도 함께 삭제됩니다.")
            }
            .fileImporter(
                isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                allowedContentTypes: importing?.types ?? []
            ) { result in
                guard let kind = importing, case .success(let url) = result else { return }
                importFile(url, as: kind)
            }
            .sheet(item: $shareBundle) { bundle in
                ShareSheet(items: bundle.items)
            }
            .onDisappear { playback.stop() }
            .paywall(for: $paywallFeature)
        }
    }

    // MARK: - AI 요약

    @ViewBuilder
    private func summarySection(_ presentation: Presentation) -> some View {
        Section {
            if summarizing {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: summaryProgress)
                    Text("장표와 발표 내용을 읽고 요약하는 중…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else if let summary = presentation.summary {
                VStack(alignment: .leading, spacing: 12) {
                    Text(summary.overview)
                        .font(.body)
                        .textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(summary.keyPoints.enumerated()), id: \.offset) { _, point in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                                Text(point)
                                    .font(.subheadline)
                            }
                        }
                    }
                    if !summary.keywords.isEmpty {
                        KeywordFlow(keywords: summary.keywords)
                    }
                }
                .padding(.vertical, 4)
                Button {
                    summarize(presentation)
                } label: {
                    Label("다시 요약하기", systemImage: summaryOpen ? "arrow.clockwise" : "lock.fill")
                }
            } else {
                let status = Summarizer.status
                if status == .available {
                    Button {
                        summarize(presentation)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI로 요약하기")
                                // 무료로 한 번 해 볼 수 있다는 말은 단추 안에서 보이게 한다(회색 설명글 끝에 두면 묻힌다).
                                if hasFreeSummaryTaste {
                                    Text("처음 한 번은 무료로 요약해 볼 수 있어요.")
                                        .font(.body)
                                        .foregroundStyle(Color.primary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                        } icon: {
                            Image(systemName: summaryOpen ? "sparkles" : "lock.fill")
                        }
                    }
                } else {
                    Label(status.message, systemImage: "sparkles")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("AI 요약")
        } footer: {
            if presentation.summary == nil && !summarizing {
                Text("장표 글자와 받아쓴 발표 내용으로 핵심만 정리해요. 기기 안에서 처리되어 밖으로 나가지 않아요.")
            }
        }
    }

    /// 무료로 받아 볼 한 번이 남았는가.
    private var hasFreeSummaryTaste: Bool { !purchases.allows(.summary) && !summaryTasteUsed }
    /// 지금 요약을 눌러도 되는가: Pro 이거나 무료 한 번이 남았다.
    private var summaryOpen: Bool { purchases.allows(.summary) || !summaryTasteUsed }

    private func summarize(_ presentation: Presentation) {
        guard summaryOpen else {
            paywallFeature = .summary
            return
        }
        let isTaste = hasFreeSummaryTaste
        summarizing = true
        summaryProgress = 0
        Task {
            do {
                let summary = try await Summarizer.summarize(presentation) { progress in
                    summaryProgress = progress
                }
                store.setSummary(summary, presentationID: presentationID)
                // 요약이 실제로 나온 뒤에만 무료 한 번을 쓴 것으로 친다.
                if isTaste { summaryTasteUsed = true }
            } catch {
                errorMessage = error.localizedDescription
            }
            summarizing = false
        }
    }

    // MARK: - 녹음

    @ViewBuilder
    private func recordingsSection(_ presentation: Presentation) -> some View {
        let recordings = presentation.allRecordings
        Section {
            ForEach(recordings) { recording in
                recordingRow(recording)
            }
            // 녹음이 없으면 어디서 켜는지 알려 준다. 촬영이 되는 기기에서만(Mac · Vision Pro 는 찍지 않는다).
            if recordings.isEmpty && Capture.isAvailable {
                Label("촬영 화면 위쪽의 '녹음'을 켜면 장표를 찍는 동안 발표를 함께 녹음해요.", systemImage: "mic")
                    .foregroundStyle(.secondary)
            }
            Button {
                guard purchases.allows(.recording) else {
                    paywallFeature = .recording
                    return
                }
                importing = .audio
            } label: {
                Label("녹음 파일 가져오기", systemImage: ProFeature.recording.icon("waveform.badge.plus"))
            }
            if !recordings.isEmpty {
                Picker("받아쓰기 언어", selection: $transcribeLanguage) {
                    ForEach(languages, id: \.self) { id in
                        Text(Transcriber.label(id)).tag(id)
                    }
                }
                .task {
                    let list = await Transcriber.languages()
                    transcribeLanguage = await Transcriber.resolve(transcribeLanguage, in: list)
                    languages = list
                }
            }
        } header: {
            Text("녹음 목록")
        } footer: {
            if recordings.isEmpty && Capture.isAvailable {
                Text("녹음은 촬영 화면이 떠 있는 동안 이어져요. 다른 앱으로 가거나 화면을 잠그면 멈췄다가, 돌아오면 다시 이어서 녹음해요.")
            } else if !recordings.isEmpty {
                Text("받아쓰면 장표마다 그때 한 말을 볼 수 있고, 검색과 AI 요약에도 쓰여요.")
            }
        }
    }

    private func recordingRow(_ recording: Recording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    togglePlay(recording)
                } label: {
                    Image(systemName: playback.recordingID == recording.id && playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(playback.recordingID == recording.id && playback.isPlaying ? Text("일시 정지") : Text("재생"))

                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.startedAt.formatted(date: .omitted, time: .shortened))
                        .font(.headline)
                    Text(recording.duration.clockText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        share(recording, subtitles: false)
                    } label: {
                        Label("녹음 내보내기", systemImage: "waveform")
                    }
                    if recording.transcript?.isEmpty == false {
                        Button {
                            share(recording, subtitles: true)
                        } label: {
                            Label("자막 내보내기 (.srt)", systemImage: "captions.bubble")
                        }
                    }
                    Button {
                        importing = .subtitles(recording)
                    } label: {
                        Label("자막 가져오기 (.srt)", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("녹음 내보내기")
                transcriptBadge(recording)
            }

            // 틀기 전에도 늘 보인다 — 끌면 그 녹음을 불러와 그 자리로 간다.
            Slider(
                value: Binding(
                    get: { playback.recordingID == recording.id ? playback.currentTime : 0 },
                    set: { time in
                        playback.load(recording, url: store.audioURL(recording.file))
                        playback.seek(to: time)
                    }),
                in: 0...max(recording.duration, 1)
            )
            .accessibilityLabel("재생 위치")
            .accessibilityValue("\(playback.currentTime.clockText) / \(recording.duration.clockText)")

            if transcribingID == recording.id {
                if let transcribeProgress {
                    ProgressView(value: transcribeProgress)
                } else {
                    ProgressView()
                }
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button(role: .destructive) {
                deletingRecording = recording
            } label: {
                Label("삭제", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func transcriptBadge(_ recording: Recording) -> some View {
        if transcribingID == recording.id {
            Text("받아쓰는 중…")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if recording.transcript != nil {
            Menu {
                Button {
                    transcribe(recording)
                } label: {
                    Label("다시 받아쓰기", systemImage: "arrow.clockwise")
                }
            } label: {
                Label("받아씀", systemImage: "text.bubble.fill")
                    .font(.caption.weight(.semibold))
            }
        } else {
            Button {
                transcribe(recording)
            } label: {
                Label("받아쓰기", systemImage: "text.bubble")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(transcribingID != nil)
        }
    }

    private func togglePlay(_ recording: Recording) {
        if playback.recordingID == recording.id, playback.isPlaying {
            playback.pause()
            return
        }
        playback.load(recording, url: store.audioURL(recording.file))
        playback.play()
    }

    private func transcribe(_ recording: Recording) {
        // 이미 녹음해 둔 것은 누구나 받아쓴다 — 잠그는 것은 새로 녹음하는 일뿐이다.
        transcribingID = recording.id
        transcribeProgress = nil
        let language = transcribeLanguage
        let url = store.audioURL(recording.file)
        Task {
            // 긴 녹음은 몇 분 걸릴 수 있어 잠깐 앱을 벗어나도 이어서 하게 한다.
            let background = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                let segments = try await Transcriber.transcribe(url: url, localeID: language) { progress in
                    Task { @MainActor in transcribeProgress = progress }
                }
                store.setTranscript(segments, locale: language, recordingID: recording.id, presentationID: presentationID)
            } catch {
                errorMessage = error.localizedDescription
            }
            transcribingID = nil
            transcribeProgress = nil
        }
    }
}

// MARK: - 녹음 · 자막 파일

extension PresentationNotesView {

    /// 녹음 또는 자막을 "발표 제목 오후 2:30.m4a" 처럼 읽히는 이름으로 꺼내 공유 시트에 넘긴다.
    private func share(_ recording: Recording, subtitles: Bool) {
        let time = recording.startedAt.formatted(date: .omitted, time: .shortened)
        let base = ExportFileName.base("\(presentation?.title ?? "") \(time)")
        let source = store.audioURL(recording.file)
        let ext = subtitles ? "srt" : (source.pathExtension.isEmpty ? "m4a" : source.pathExtension)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent("\(base).\(ext)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if subtitles {
                try Data(Subtitles.srt(from: recording.transcript ?? []).utf8).write(to: url)
            } else {
                try FileManager.default.copyItem(at: source, to: url)
            }
            shareBundle = ShareBundle(items: [url])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFile(_ url: URL, as kind: ImportKind) {
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            switch kind {
            case .audio:
                do {
                    try await store.importRecording(from: url, into: presentationID)
                } catch {
                    errorMessage = String(localized: "이 녹음 파일을 열지 못했어요.")
                }
            case .subtitles(let recording):
                let text = (try? String(contentsOf: url, encoding: .utf8))
                    ?? (try? String(contentsOf: url, encoding: .utf16))
                    ?? ""
                let segments = Subtitles.segments(from: text)
                guard !segments.isEmpty else {
                    errorMessage = String(localized: "이 파일에서 자막을 읽지 못했어요.")
                    return
                }
                let locale = recording.transcriptLocale ?? transcribeLanguage
                store.setTranscript(segments, locale: locale, recordingID: recording.id, presentationID: presentationID)
            }
        }
    }
}

/// 키워드를 줄바꿈되는 칩으로 보여 준다.
private struct KeywordFlow: View {
    let keywords: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(keywords, id: \.self) { keyword in
                Text(keyword)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(.tint)
            }
        }
    }
}

/// 가로로 채우다 넘치면 다음 줄로 넘기는 레이아웃.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.indices.isEmpty && current.width + spacing + size.width > width {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width += (current.indices.isEmpty ? 0 : spacing) + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
