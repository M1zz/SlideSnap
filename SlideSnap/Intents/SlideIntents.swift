//
//  SlideIntents.swift
//  SlideSnap
//
//  장표를 Siri · Spotlight · 단축어가 알아보게 한다.
//
//  - Spotlight: 장표마다 찍힌 글자(OCR)와 내 메모를 싣는다. 단어 하나로 그 장표가 썸네일과 함께 뜬다.
//  - "장표스냅에서 슬라이드 찍어줘": 카메라를 바로 연다.
//  - "장표스냅에서 장표 찾아줘": 무엇을 찾을지 묻고, 맞는 장표들을 보여 준다. 누르면 그 장표가 열린다.
//  - "장표스냅에서 <발표> 글자 가져와": 발표의 장표 글자 · 메모를 글로 돌려준다(메모 · 요약 앱으로 이어진다).
//  - "장표스냅에서 <발표> PDF 만들어": 한 장씩 PDF 파일을 돌려준다(무료 칸과 같은 배치).
//  - 단축어 '사진을 장표로 가져오기': 다른 앱이 넘긴 사진을 공유 확장과 같은 수신함에 넣는다.
//
//  읽기는 Store 인스턴스를 거치지 않고 store.json 을 바로 읽는다. 인텐트는 화면 없이도 돌기 때문이다.
//  색인(IndexedEntity)은 iOS 18 부터라 그 부분만 나눠 둔다.
//

import AppIntents
import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import CoreTransferable
import SlideSnapModels
import DeckExport

// MARK: - 장표

struct SlideEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("장표", comment: "Siri/Spotlight: one captured slide")
    )
    static let defaultQuery = SlideQuery()

    let id: UUID
    let presentationID: UUID
    let presentationTitle: String
    let number: Int
    /// 내 메모와 장표 글자. 검색 · 색인에 쓴다.
    let text: String
    let thumbnailURL: URL?
    /// 보이는 그림(보정본이 켜져 있으면 보정본). 단축어로 넘길 때 쓴다.
    let imageURL: URL

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(presentationTitle)",
            subtitle: LocalizedStringResource("\(number)번째 장표", comment: "Siri/Spotlight subtitle. Argument is the slide number"),
            image: thumbnailURL.map { .init(url: $0) }
        )
    }

    static func all() -> [SlideEntity] {
        let images = SlideLibrary.imagesDirectory
        return SlideLibrary.read().flatMap { presentation in
            presentation.slides.enumerated().map { index, slide in
                SlideEntity(
                    id: slide.id,
                    presentationID: presentation.id,
                    presentationTitle: presentation.title,
                    number: index + 1,
                    text: [slide.memo ?? "", slide.recognizedText ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"),
                    thumbnailURL: images.appendingPathComponent(slide.thumbFile),
                    imageURL: images.appendingPathComponent(slide.isEnhanced ? (slide.enhancedFile ?? slide.correctedFile) : slide.correctedFile)
                )
            }
        }
    }
}

/// 단축어에서 다음 동작으로 넘기면 장표 그림이, 글자를 받는 동작이면 장표 글자가 간다.
extension SlideEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jpeg) { SentTransferredFile($0.imageURL) }
        ProxyRepresentation(exporting: \.text)
    }
}

@available(iOS 18.0, *)
extension SlideEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.textContent = text
        set.thumbnailURL = thumbnailURL
        return set
    }
}

struct SlideQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [SlideEntity] {
        let wanted = Set(identifiers)
        return SlideEntity.all().filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [SlideEntity] {
        SlideLibrary.search(string)
    }

    /// 가장 최근 발표의 장표부터(store.json 은 새 발표가 앞에 온다).
    func suggestedEntities() async throws -> [SlideEntity] {
        Array(SlideEntity.all().prefix(20))
    }
}

// MARK: - 장표 찾기

struct FindSlidesIntent: AppIntent {
    static let title = LocalizedStringResource("장표 찾기", comment: "Siri: find slides by a word")
    static let description = IntentDescription(
        LocalizedStringResource("장표에 찍힌 글자와 내 메모에서 단어를 찾습니다.", comment: "Siri: find slides description")
    )

    @Parameter(title: LocalizedStringResource("찾을 말", comment: "Siri: search word parameter"),
               description: LocalizedStringResource("장표에 찍힌 글자나 내 메모에서 찾을 단어", comment: "Siri: search word parameter description"),
               requestValueDialog: IntentDialog(LocalizedStringResource("어떤 말을 찾을까요?", comment: "Siri: ask what to search")))
    var query: String

    func perform() async throws -> some IntentResult & ReturnsValue<[SlideEntity]> & ProvidesDialog {
        let found = SlideLibrary.search(query)
        let dialog = found.isEmpty
            ? IntentDialog(LocalizedStringResource("‘\(query)’ 글자가 들어간 장표가 없어요.", comment: "Siri: no slide found. Argument is the search word"))
            : IntentDialog(LocalizedStringResource("‘\(query)’ 글자가 들어간 장표 \(found.count)장을 찾았어요.", comment: "Siri: slides found. Arguments: search word, count"))
        return .result(value: found, dialog: dialog)
    }
}

/// 장표를 연다. Spotlight · Siri 결과를 누르면 여기로 온다.
struct OpenSlideIntent: OpenIntent {
    static let title = LocalizedStringResource("장표 열기", comment: "Siri/Spotlight: open a slide")
    static let description = IntentDescription(
        LocalizedStringResource("찍어 둔 장표를 앱에서 엽니다.", comment: "Siri: open slide description")
    )

    @Parameter(title: LocalizedStringResource("장표", comment: "Siri: slide parameter"),
               description: LocalizedStringResource("열어 볼 장표", comment: "Siri: slide parameter description"))
    var target: SlideEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.slideRequest = SlideRoute(presentationID: target.presentationID, slideID: target.id)
        return .result()
    }
}

// MARK: - 발표

struct PresentationEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("intent.presentation", defaultValue: "발표", comment: "Siri/Shortcuts: one presentation (a group of slides), singular")
    )
    static let defaultQuery = PresentationQuery()

    let id: UUID
    let title: String
    let slideCount: Int
    /// 장표 글자 · 메모를 이어 붙인 글. 단축어로 글을 넘길 때 쓴다.
    let text: String

    init(_ presentation: Presentation) {
        id = presentation.id
        title = presentation.title
        slideCount = presentation.slides.count
        text = SlideLibrary.text(of: presentation)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: LocalizedStringResource("장표 \(slideCount)장", comment: "Siri/Shortcuts subtitle. Argument is the slide count")
        )
    }

    /// 장표가 있는 발표만, 새 발표부터.
    static func all() -> [PresentationEntity] {
        SlideLibrary.read().filter { !$0.slides.isEmpty }.map(PresentationEntity.init)
    }
}

extension PresentationEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.text)
    }
}

@available(iOS 18.0, *)
extension PresentationEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.textContent = text
        return set
    }
}

struct PresentationQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [PresentationEntity] {
        let wanted = Set(identifiers)
        return PresentationEntity.all().filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [PresentationEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return PresentationEntity.all().filter {
            $0.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    func suggestedEntities() async throws -> [PresentationEntity] {
        Array(PresentationEntity.all().prefix(20))
    }
}

/// 발표를 고르지 않으면 가장 최근 발표.
private func presentationOrLatest(_ chosen: PresentationEntity?) throws -> Presentation {
    let all = SlideLibrary.read().filter { !$0.slides.isEmpty }
    if let chosen, let found = all.first(where: { $0.id == chosen.id }) { return found }
    if chosen == nil, let latest = all.first { return latest }
    throw SlideIntentError.noPresentation
}

enum SlideIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noPresentation
    case noPhotos
    case cannotSave

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noPresentation: LocalizedStringResource("아직 찍은 장표가 없어요.", comment: "Siri: there is no presentation yet")
        case .noPhotos: LocalizedStringResource("가져올 사진이 없어요.", comment: "Siri: no image was passed in")
        case .cannotSave: LocalizedStringResource("사진을 담지 못했어요. 다시 시도해 주세요.", comment: "Siri: failed to store the photos")
        }
    }
}

// MARK: - 발표 글자 · PDF

/// 발표의 장표 글자와 메모를 글로 돌려준다. 메모 · 요약 · 번역 앱으로 이어 쓰라고.
struct GetPresentationTextIntent: AppIntent {
    static let title = LocalizedStringResource("발표 글자 가져오기", comment: "Siri: get the text of a presentation")
    static let description = IntentDescription(
        LocalizedStringResource("발표의 장표에 찍힌 글자와 내 메모를 글로 가져옵니다. 고르지 않으면 가장 최근 발표입니다.", comment: "Siri: get text description")
    )

    @Parameter(title: LocalizedStringResource("intent.presentation", defaultValue: "발표", comment: "Siri/Shortcuts: one presentation (a group of slides), singular"),
               description: LocalizedStringResource("비워 두면 가장 최근 발표", comment: "Siri: presentation parameter description"))
    var presentation: PresentationEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$presentation)의 글자 가져오기")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let found = try presentationOrLatest(presentation)
        let text = SlideLibrary.text(of: found)
        return .result(
            value: text,
            dialog: IntentDialog(LocalizedStringResource("‘\(found.title)’ 장표 \(found.slides.count)장의 글자를 가져왔어요.", comment: "Siri: text fetched. Arguments: presentation title, slide count"))
        )
    }
}

/// 발표를 한 장씩 PDF 로 만들어 돌려준다(무료 칸과 같은 배치 — 두 장 · 네 장씩은 앱에서).
struct MakePresentationPDFIntent: AppIntent {
    static let title = LocalizedStringResource("발표 PDF 만들기", comment: "Siri: make a PDF of a presentation")
    static let description = IntentDescription(
        LocalizedStringResource("발표의 장표를 한 장씩 담은 PDF를 만듭니다. 고르지 않으면 가장 최근 발표입니다.", comment: "Siri: make PDF description")
    )

    @Parameter(title: LocalizedStringResource("intent.presentation", defaultValue: "발표", comment: "Siri/Shortcuts: one presentation (a group of slides), singular"),
               description: LocalizedStringResource("비워 두면 가장 최근 발표", comment: "Siri: presentation parameter description"))
    var presentation: PresentationEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$presentation) PDF 만들기")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let found = try presentationOrLatest(presentation)
        let images = SlideLibrary.imagesDirectory
        let pages = found.slides.map {
            PDFExporter.Page(imageURL: images.appendingPathComponent($0.isEnhanced ? ($0.enhancedFile ?? $0.correctedFile) : $0.correctedFile),
                             memo: $0.memo)
        }
        let title = found.title
        guard let url = await Task.detached(priority: .userInitiated, operation: {
            PDFExporter.makePDF(title: title, pages: pages)
        }).value else { throw SlideIntentError.cannotSave }
        let file = IntentFile(fileURL: url, filename: url.lastPathComponent, type: .pdf)
        return .result(
            value: file,
            dialog: IntentDialog(LocalizedStringResource("‘\(title)’ PDF를 만들었어요.", comment: "Siri: PDF made. Argument is the presentation title"))
        )
    }
}

// MARK: - 사진 가져오기

/// 다른 앱 · 단축어가 넘긴 사진을 장표로 담는다. 공유 확장과 같은 수신함을 거쳐서,
/// 반듯하게 펴기 · 무료 발표 한도는 앱이 하던 대로 한다(→ PresentationListView.importSharedPhotos).
struct ImportPhotosIntent: AppIntent {
    static let title = LocalizedStringResource("사진을 장표로 가져오기", comment: "Shortcuts: import photos as slides")
    static let description = IntentDescription(
        LocalizedStringResource("사진을 반듯하게 펴서 발표 하나로 정리합니다.", comment: "Shortcuts: import photos description")
    )

    @Parameter(title: LocalizedStringResource("사진", comment: "Shortcuts: photos parameter"),
               supportedTypeIdentifiers: ["public.image"],
               requestValueDialog: IntentDialog(LocalizedStringResource("어떤 사진을 가져올까요?", comment: "Siri: ask which photos")))
    var photos: [IntentFile]

    @Parameter(title: LocalizedStringResource("발표 제목", comment: "Shortcuts: presentation title parameter"),
               description: LocalizedStringResource("비워 두면 찍은 날짜로 붙입니다", comment: "Shortcuts: title parameter description"))
    var presentationTitle: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$photos)을 장표로 가져오기") {
            \.$presentationTitle
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !photos.isEmpty else { throw SlideIntentError.noPhotos }
        let id = UUID()
        guard let directory = try? ShareInbox.makeBatchDirectory(id) else { throw SlideIntentError.cannotSave }
        var files: [String] = []
        var dates: [Date?] = []
        for (index, photo) in photos.enumerated() {
            let ext = photo.type?.preferredFilenameExtension ?? photo.fileURL?.pathExtension ?? "jpg"
            let name = String(format: "%04d", index + 1) + "." + (ext.isEmpty ? "jpg" : ext)
            let url = directory.appendingPathComponent(name)
            do {
                if let source = photo.fileURL {
                    _ = source.startAccessingSecurityScopedResource()
                    defer { source.stopAccessingSecurityScopedResource() }
                    try FileManager.default.copyItem(at: source, to: url)
                } else {
                    try photo.data.write(to: url)
                }
            } catch { continue }
            files.append(name)
            dates.append(ShareInbox.captureDate(of: url))
        }
        guard !files.isEmpty else {
            ShareInbox.discard(id)
            throw SlideIntentError.noPhotos
        }
        let manifest = ShareInbox.Manifest(
            id: id,
            title: presentationTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            files: files,
            capturedAt: dates,
            enhance: false,
            createdAt: Date()
        )
        do { try ShareInbox.commit(manifest) } catch {
            ShareInbox.discard(id)
            throw SlideIntentError.cannotSave
        }
        // 앱이 떠 있으면 지금 정리하고, 아니면 다음에 열 때 정리한다.
        await MainActor.run { AppRouter.shared.sharedImportRequest &+= 1 }
        return .result(dialog: IntentDialog(LocalizedStringResource("사진 \(files.count)장을 받았어요. 반듯하게 펴서 발표로 정리할게요.", comment: "Siri: photos queued. Argument is the photo count")))
    }
}

// MARK: - 찍기

struct CaptureSlidesIntent: AppIntent {
    static let title = LocalizedStringResource("장표 찍기", comment: "Siri: open the camera to capture slides")
    static let description = IntentDescription(
        LocalizedStringResource("카메라를 바로 열어 장표를 찍습니다.", comment: "Siri: capture slides description")
    )
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.cameraLaunchRequest &+= 1
        return .result()
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// 시스템이 '카메라 앱' 으로 부르는 자리(동작 버튼 · 카메라 컨트롤)에 장표스냅 카메라를 알린다.
/// 단축어 목록에는 위 '장표 찍기' 하나만 보이게 숨긴다(같은 일을 두 번 보이지 않게).
/// Apple 의 카메라 스키마(.camera.startCapture)는 촬영 모드 · 렌즈 · 타이머를 받아야 해서 맞지 않아 쓰지 않는다.
@available(iOS 18.0, *)
struct StartSlideCaptureIntent: CameraCaptureIntent {
    static let title = LocalizedStringResource("장표 찍기", comment: "Siri: open the camera to capture slides")
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.cameraLaunchRequest &+= 1
        return .result()
    }
}
#endif

// MARK: - Siri 문구

struct SlideSnapShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureSlidesIntent(),
            phrases: [
                "Take photos of the slides with \(.applicationName)",
                "Capture slides with \(.applicationName)",
                "Scan a slide with \(.applicationName)",
                "Open \(.applicationName) camera"
            ],
            shortTitle: "Capture Slides",
            systemImageName: "camera.viewfinder"
        )
        AppShortcut(
            intent: FindSlidesIntent(),
            phrases: [
                "Look for a slide in \(.applicationName)",
                "Find a slide in \(.applicationName)",
                "Search slides in \(.applicationName)"
            ],
            shortTitle: "Find Slides",
            systemImageName: "text.magnifyingglass"
        )
        AppShortcut(
            intent: GetPresentationTextIntent(),
            phrases: [
                "Copy the text from my slides in \(.applicationName)",
                "Get the text of \(\.$presentation) in \(.applicationName)",
                "Get slide text from \(.applicationName)",
                "Get the text from my latest slides in \(.applicationName)"
            ],
            shortTitle: "Get Slide Text",
            systemImageName: "doc.plaintext"
        )
        AppShortcut(
            intent: MakePresentationPDFIntent(),
            phrases: [
                "Turn my slides into a PDF with \(.applicationName)",
                "Make a PDF of \(\.$presentation) in \(.applicationName)",
                "Make a PDF of my slides in \(.applicationName)",
                "Export my slides as PDF with \(.applicationName)"
            ],
            shortTitle: "Make PDF",
            systemImageName: "doc.richtext"
        )
    }
}

// MARK: - 저장된 발표 읽기 · 색인

enum SlideLibrary {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }
    static var imagesDirectory: URL { documents.appendingPathComponent("Images", isDirectory: true) }

    /// store.json 을 그대로 읽는다. 못 읽으면 빈 목록 (Store 와 같은 파일, 같은 형식).
    static func read() -> [Presentation] {
        guard let data = try? Data(contentsOf: documents.appendingPathComponent("store.json")) else { return [] }
        return (try? JSONDecoder().decode([Presentation].self, from: data)) ?? []
    }

    /// 발표 하나를 글로 — 제목, 그리고 장표마다 번호 · 내 메모 · 장표 글자. 글자가 없는 장표는 번호도 뺀다.
    static func text(of presentation: Presentation) -> String {
        let slides = presentation.slides.enumerated().compactMap { index, slide -> String? in
            let body = [slide.memo, slide.recognizedText]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            return body.isEmpty ? nil : "[\(index + 1)]\n\(body)"
        }
        return ([presentation.title] + slides).joined(separator: "\n\n")
    }

    /// 발표 제목 · 내 메모 · 장표 글자에서 찾는다(대소문자 · 악센트 무시). 앱 안 검색과 같은 기준.
    static func search(_ raw: String) -> [SlideEntity] {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        func matches(_ s: String) -> Bool { s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return SlideEntity.all().filter { matches($0.presentationTitle) || matches($0.text) }
    }

    private static var pending: Task<Void, Never>?

    /// 저장할 때마다 부른다. 잇달아 저장하면 마지막 한 번만 색인한다.
    @MainActor
    static func scheduleReindex() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await reindex()
        }
    }

    static func reindex() async {
        guard #available(iOS 18.0, *) else { return }
        let index = CSSearchableIndex.default()
        try? await index.deleteAppEntities(ofType: SlideEntity.self)
        try? await index.indexAppEntities(SlideEntity.all())
        try? await index.deleteAppEntities(ofType: PresentationEntity.self)
        try? await index.indexAppEntities(PresentationEntity.all())
        // Siri 문구의 '<발표>' 자리에 들어갈 이름을 지금 발표들로 바꾼다.
        SlideSnapShortcuts.updateAppShortcutParameters()
    }
}
