import SwiftUI
import AVFoundation
import SlideSnapModels

/// 앱 데이터 저장소.
/// 메타데이터는 Documents/store.json, 이미지는 Documents/Images/ 아래에 보관합니다.
@MainActor
final class Store: ObservableObject {

    @Published private(set) var presentations: [Presentation] = []

    private let fileManager = FileManager.default

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var storeFileURL: URL {
        documentsURL.appendingPathComponent("store.json")
    }

    /// 장표 사진 폴더. 처음 부를 때 한 번 만든다(장표마다 폴더가 있는지 묻지 않게).
    private(set) lazy var imagesDirectoryURL: URL = directory("Images")

    /// 녹음 폴더.
    private(set) lazy var audioDirectoryURL: URL = directory("Audio")

    private func directory(_ name: String) -> URL {
        let url = documentsURL.appendingPathComponent(name, isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// iCloud 동기화. 켜져 있으면 로컬 변경을 여기에 알린다.
    weak var sync: CloudSync?

    init() {
        load()
        backfillOCR()
    }

    /// 로컬 변경을 iCloud 동기화 대기열에 올린다.
    private func track(save: [SyncRecordID] = [], delete: [SyncRecordID] = []) {
        sync?.track(save: save, delete: delete)
    }

    /// 발표 하나와 그 안의 장표·녹음 전부를 가리키는 동기화 레코드 id들.
    private func recordIDs(of presentation: Presentation) -> [SyncRecordID] {
        [.presentation(presentation.id)]
            + presentation.slides.map { .slide($0.id) }
            + presentation.allRecordings.map { .recording($0.id) }
    }

    // MARK: - 영속화

    private func load() {
        guard let data = try? Data(contentsOf: storeFileURL) else { return }
        guard let decoded = try? JSONDecoder().decode([Presentation].self, from: data) else {
            // 못 읽은 원본을 옆에 남긴다 — 빈 목록으로 시작해 다음 저장이 덮어써도 되찾을 수 있게
            try? FileManager.default.copyItem(at: storeFileURL, to: storeFileURL.appendingPathExtension("unreadable"))
            return
        }
        presentations = decoded
    }

    /// 저장은 한 줄로 선 뒤쪽 대기열에서 한다. 발표가 커지면(받아쓴 글 · 인식한 글) JSON 을 만들고
    /// 쓰는 데 시간이 들어서, 메인 스레드에서 하면 고칠 때마다 화면이 멈칫한다. 대기열이 한 줄이라 순서는 지켜진다.
    ///
    /// 같은 순간에 몰린 변경은 한 번만 적는다. iCloud 에서 레코드 수백 개를 받으면 레코드마다 불려
    /// store.json 을 그만큼 통째로 다시 썼다(MetricKit disk_write). 이번 차례가 끝난 뒤의 모습 하나만 적는다.
    private func persist() {
        SlideLibrary.scheduleReindex()
        guard !persistScheduled else { return }
        persistScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.persistScheduled = false
            let snapshot = self.presentations
            let url = self.storeFileURL
            Self.saveQueue.async {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? data.write(to: url, options: .atomic)
            }
        }
    }
    private var persistScheduled = false

    private static let saveQueue = DispatchQueue(label: "com.leeo.slidesnap.store.save", qos: .utility)

    // MARK: - 발표

    static func defaultTitle() -> String {
        PresentationNaming.title(for: Date())
    }

    @discardableResult
    func addPresentation(title: String) -> Presentation {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let presentation = Presentation(
            id: UUID(),
            title: trimmed.isEmpty ? Self.defaultTitle() : trimmed,
            createdAt: Date(),
            slides: []
        )
        presentations.insert(presentation, at: 0)
        persist()
        track(save: [.presentation(presentation.id)])
        return presentation
    }

    // MARK: - 초안 발표

    /// 아직 장표가 한 장도 없어 목록에 노출하지 않는 발표.
    ///
    /// 카메라·사진 가져오기는 "시작"하는 순간에는 초안만 만들고, 첫 장표가 실제로
    /// 저장될 때 비로소 목록에 올린다. 시작 시점에 바로 `presentations`에 넣으면
    /// 촬영을 하기도 전에 "0장" 발표가 목록에 나타났다가, 안 찍고 닫으면 다시
    /// 사라지는 깜빡임이 생긴다.
    ///
    /// 초안은 파일로 저장하지 않으므로 앱이 꺼져도 찌꺼기가 남지 않는다.
    ///
    /// 사진 가져오기가 아직 돌고 있는데 카메라를 열 수도 있으므로 여러 개를 동시에 담는다.
    private var drafts: [UUID: Presentation] = [:]

    /// 목록에 노출하지 않는 초안 발표를 만든다.
    @discardableResult
    func beginDraftPresentation(title: String, createdAt: Date? = nil) -> Presentation {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let presentation = Presentation(
            id: UUID(),
            title: trimmed.isEmpty ? Self.defaultTitle() : trimmed,
            createdAt: createdAt ?? Date(),
            slides: []
        )
        drafts[presentation.id] = presentation
        return presentation
    }

    /// 초안을 목록 맨 위로 올린다. 해당 id의 초안이 없으면 아무것도 하지 않는다.
    func promoteDraft(_ id: UUID) {
        guard let presentation = drafts.removeValue(forKey: id) else { return }
        presentations.insert(presentation, at: 0)
        persist()
        track(save: recordIDs(of: presentation))
    }

    /// 초안을 버린다(목록에 올린 적이 없으므로 목록은 그대로).
    func discardDraft(_ id: UUID) {
        guard let presentation = drafts.removeValue(forKey: id) else { return }
        for slide in presentation.slides { deleteFiles(of: slide) }
        for recording in presentation.allRecordings { deleteFiles(of: recording) }
    }

    // MARK: - 예시 발표

    /// 첫 안내에서 해 본 장표를 담아 둔 발표의 id. 이 기기에만 적는다.
    /// 예시는 사용자가 찍은 것이 아니다 — 이어 찍기 · 무료 발표 한도 · 사용 기록에서 뺀다(→ `ownPresentations`).
    private static let sampleKey = "samplePresentationID"

    private var sampleID: UUID? {
        UserDefaults.standard.string(forKey: Self.sampleKey).flatMap(UUID.init)
    }

    /// 예시 발표를 뺀, 사용자가 직접 담은 발표들.
    var ownPresentations: [Presentation] {
        guard let sampleID else { return presentations }
        return presentations.filter { $0.id != sampleID }
    }

    /// 안내에서 해 본 장표 한 장으로 예시 발표를 만든다. 열어 보고, 찾고, 내보내 볼 것이 첫날부터 남는다.
    func addSample(title: String, image: UIImage, quad: Quad?) async {
        let presentation = beginDraftPresentation(title: title)
        UserDefaults.standard.set(presentation.id.uuidString, forKey: Self.sampleKey)
        if await addSlide(image: image, to: presentation.id, detectedQuad: quad) == nil {
            discardDraft(presentation.id)
        }
    }

    func renamePresentation(_ id: UUID, to title: String) {
        guard let index = presentations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presentations[index].title = trimmed
        persist()
        track(save: [.presentation(id)])
    }

    /// 발표 자체에 태그를 달거나 뗀다. 즐겨찾기는 별표 태그(`SlideTag.star`)다.
    func setTag(_ tag: String, on: Bool, presentationID id: UUID) {
        guard let name = SlideTag.clean(tag),
              let index = presentations.firstIndex(where: { $0.id == id }) else { return }
        var tags = presentations[index].ownTags ?? []
        guard tags.contains(where: { SlideTag.same($0, name) }) != on else { return }
        if on {
            tags.append(allTags.first { SlideTag.same($0, name) } ?? name)
        } else {
            tags.removeAll { SlideTag.same($0, name) }
        }
        presentations[index].ownTags = tags
        persist()
        track(save: [.presentation(id)])
    }

    func deletePresentation(_ id: UUID) {
        if drafts[id] != nil { discardDraft(id); return }
        guard let index = presentations.firstIndex(where: { $0.id == id }) else { return }
        for slide in presentations[index].slides {
            deleteFiles(of: slide)
        }
        for recording in presentations[index].allRecordings {
            deleteFiles(of: recording)
        }
        let removed = presentations.remove(at: index)
        persist()
        track(delete: recordIDs(of: removed))
    }

    func presentation(_ id: UUID) -> Presentation? {
        if let match = presentations.first(where: { $0.id == id }) { return match }
        return drafts[id]
    }

    /// 여러 발표를 하나로 병합한다.
    /// - 목록 순서상 가장 위(가장 최근)인 선택 발표를 대상으로 삼고, 나머지 선택 발표의
    ///   장표를 목록 순서대로 그 뒤에 이어 붙인다. 소스 발표는 제거한다.
    /// - 이미지 파일은 그대로 재사용하므로 재보정/복사가 없다(장표가 그대로 옮겨감).
    /// - Returns: 병합 결과가 담긴 대상 발표 id. 선택이 2개 미만이면 nil.
    @discardableResult
    func mergePresentations(_ ids: Set<UUID>) -> UUID? {
        // presentations의 현재 순서를 유지한 채 선택된 것만 추린다.
        let selected = presentations.filter { ids.contains($0.id) }
        guard selected.count >= 2, let target = selected.first,
              let tIndex = presentations.firstIndex(where: { $0.id == target.id }) else { return nil }

        // 대상 외 소스들의 장표를 목록 순서대로 이어 붙인다.
        let sources = selected.dropFirst()
        let appendedSlides = sources.flatMap { $0.slides }
        presentations[tIndex].slides.append(contentsOf: appendedSlides)
        let appendedRecordings = sources.flatMap { $0.allRecordings }
        if !appendedRecordings.isEmpty {
            presentations[tIndex].recordings = presentations[tIndex].allRecordings + appendedRecordings
        }
        // 합치면 내용이 바뀌므로 예전 요약은 버린다.
        presentations[tIndex].summary = nil

        // 소스 발표 제거 — 장표(이미지·음성 파일)는 대상으로 옮겨갔으니 파일은 지우지 않는다.
        let removeIDs = Set(sources.map { $0.id })
        presentations.removeAll { removeIDs.contains($0.id) }
        persist()
        track(
            save: [.presentation(target.id)]
                + appendedSlides.map { .slide($0.id) }
                + appendedRecordings.map { .recording($0.id) },
            delete: removeIDs.map { .presentation($0) }
        )
        return target.id
    }

    // MARK: - 장표

    /// 촬영한 사진을 감지·보정·저장. 무거운 처리는 백그라운드에서 수행됩니다.
    /// - Parameter detectedQuad: 촬영 화면에서 실시간으로 잡아 둔 모서리(있으면 그대로 사용).
    /// - Returns: 담은 장표의 id. 처리에 실패하면 nil.
    @discardableResult
    func addSlide(
        image: UIImage,
        to presentationID: UUID,
        detectedQuad: Quad? = nil,
        createdAt: Date? = nil,
        enhance: Bool = false
    ) async -> UUID? {
        await addMeasuredSlide(image: image, to: presentationID, detectedQuad: detectedQuad,
                               createdAt: createdAt, enhance: enhance)?.id
    }

    /// `addSlide` 와 같고, 담은 장표가 읽기에 충분히 또렷한지도 돌려준다(촬영 화면이 '선명하게 다시 찍기' 를 권할 때 쓴다).
    @discardableResult
    func addMeasuredSlide(
        image: UIImage,
        to presentationID: UUID,
        detectedQuad: Quad? = nil,
        createdAt: Date? = nil,
        enhance: Bool = false,
        pinned: Bool = false,
        focal: CGFloat? = nil
    ) async -> (id: UUID, legibility: CaptureLegibility)? {
        let directory = imagesDirectoryURL
        let made = await Task.detached(priority: .userInitiated) {
            SlideFactory.makeMeasuredSlide(
                from: image, in: directory, detectedQuad: detectedQuad,
                createdAt: createdAt, enhance: enhance, pinned: pinned, focal: focal
            )
        }.value

        guard let made else { return nil }
        let (slide, legibility) = made
        // 첫 장표가 만들어졌으니 이제 목록에 보여 준다.
        promoteDraft(presentationID)
        guard let index = presentations.firstIndex(where: { $0.id == presentationID }) else { return nil }
        presentations[index].slides.append(slide)
        persist()
        track(save: [.presentation(presentationID), .slide(slide.id)])
        return (slide.id, legibility)
    }

    /// 잘못 찍은 장표를 새로 찍은 사진으로 바꾼다. 자리 · id · 찍은 시각(녹음 속 위치) · 메모 · 공부 표시는 그대로 두고,
    /// 그림 · 모서리 · 인식한 글자만 새것으로 바꾼다. 또렷하게 보정을 켜 둔 장표면 새 사진도 보정한다.
    /// - Returns: 바꿨으면 true.
    @discardableResult
    func replaceSlide(_ slideID: UUID, in presentationID: UUID, with image: UIImage, detectedQuad: Quad? = nil, pinned: Bool = false, focal: CGFloat? = nil) async -> Bool {
        guard let old = presentation(presentationID)?.slides.first(where: { $0.id == slideID }) else { return false }
        let directory = imagesDirectoryURL
        let made = await Task.detached(priority: .userInitiated) {
            SlideFactory.makeMeasuredSlide(
                from: image, in: directory, detectedQuad: detectedQuad,
                createdAt: old.createdAt, enhance: old.isEnhanced, pinned: pinned, focal: focal
            )?.slide
        }.value
        guard let made else { return false }

        // 기다리는 사이 장표가 지워졌으면 새 파일만 치운다.
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else {
            deleteFiles(of: made)
            return false
        }
        let current = presentations[pIndex].slides[sIndex]
        var replaced = Slide(
            id: slideID,
            createdAt: current.createdAt,
            originalFile: made.originalFile,
            correctedFile: made.correctedFile,
            thumbFile: made.thumbFile,
            corners: made.corners,
            autoDetected: made.autoDetected,
            recognizedText: made.recognizedText,
            enhanced: made.enhanced,
            enhancedFile: made.enhancedFile,
            focal: made.focal
        )
        replaced.memo = current.memo
        replaced.studyMark = current.studyMark
        replaced.tags = current.tags
        deleteFiles(of: current)
        presentations[pIndex].slides[sIndex] = replaced
        // 예전 그림으로 만든 복습 문제는 맞지 않으니 뺀다.
        var saves: [SyncRecordID] = [.slide(slideID)]
        if presentations[pIndex].quiz?.contains(where: { $0.slideID == slideID }) == true {
            presentations[pIndex].quiz?.removeAll { $0.slideID == slideID }
            saves.append(.presentation(presentationID))
        }
        persist()
        track(save: saves)
        return true
    }

    /// 사진 앱에서 고른 이미지들을 순서대로 감지·보정해 발표에 넣습니다.
    /// 메모리를 아끼려고 한 장씩 로드→처리→해제하며, 진행 상황을 콜백으로 알립니다.
    func importImages(
        _ providers: [NSItemProvider],
        to presentationID: UUID,
        onProgress: @escaping (_ done: Int, _ total: Int) -> Void
    ) async {
        let total = providers.count
        onProgress(0, total)
        for (index, provider) in providers.enumerated() {
            if let image = await Self.loadUIImage(from: provider) {
                await addSlide(image: image, to: presentationID)
            }
            onProgress(index + 1, total)
        }
    }

    /// 공유 익스텐션이 수신함에 넣어 둔 사진 묶음을 발표 하나로 만든다.
    /// 익스텐션에서 정한 순서·제목·보정 여부를 따르고, 발표 날짜는 가장 이른 촬영 시각으로 둔다.
    /// 끝나면 묶음 폴더를 지운다.
    /// - Parameters:
    ///   - existingID: 새 발표 대신 이 발표 뒤에 이어 붙인다(무료 발표를 다 채웠을 때 — 받은 사진은 버리지 않는다).
    ///   - allowsEnhance: 또렷하게 보정을 쓸 수 있는가. 아니면 익스텐션에서 골랐어도 하지 않는다.
    /// - Returns: 장표를 넣은 발표 id. 한 장도 넣지 못했으면 nil.
    func importSharedBatch(
        _ manifest: ShareInbox.Manifest,
        into existingID: UUID? = nil,
        allowsEnhance: Bool,
        onProgress: @escaping (_ done: Int, _ total: Int) -> Void
    ) async -> UUID? {
        defer { ShareInbox.discard(manifest.id) }
        guard let directory = ShareInbox.batchURL(manifest.id) else { return nil }

        let dates = manifest.capturedAt
        let title = manifest.title.isEmpty ? ShareInbox.defaultTitle(for: dates) : manifest.title
        let existing = existingID.flatMap { self.presentation($0) }
        let presentation = existing ?? beginDraftPresentation(title: title, createdAt: dates.compactMap { $0 }.min())
        let countBefore = presentation.slides.count
        let enhance = manifest.enhance && allowsEnhance

        let total = manifest.files.count
        onProgress(0, total)
        for (index, file) in manifest.files.enumerated() {
            let url = directory.appendingPathComponent(file)
            let image = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)
            }.value
            if let image {
                let capturedAt = index < dates.count ? dates[index] : nil
                await addSlide(image: image, to: presentation.id, createdAt: capturedAt, enhance: enhance)
            }
            onProgress(index + 1, total)
        }

        // 한 장도 못 넣었으면 새로 만든 발표는 지우고, 이어 붙이려던 발표는 그대로 둔다.
        if (self.presentation(presentation.id)?.slides.count ?? 0) == countBefore {
            if existing == nil { deletePresentation(presentation.id) }
            return nil
        }
        return presentation.id
    }

    private static func loadUIImage(from provider: NSItemProvider) async -> UIImage? {
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
    }

    func deleteSlide(_ slideID: UUID, from presentationID: UUID) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }
        deleteFiles(of: presentations[pIndex].slides[sIndex])
        presentations[pIndex].slides.remove(at: sIndex)
        persist()
        track(save: [.presentation(presentationID)], delete: [.slide(slideID)])
    }

    /// 선택한 장표들을 한 번에 삭제합니다.
    func deleteSlides(_ slideIDs: Set<UUID>, from presentationID: UUID) {
        guard !slideIDs.isEmpty,
              let pIndex = presentations.firstIndex(where: { $0.id == presentationID }) else { return }
        for slide in presentations[pIndex].slides where slideIDs.contains(slide.id) {
            deleteFiles(of: slide)
        }
        presentations[pIndex].slides.removeAll { slideIDs.contains($0.id) }
        persist()
        track(save: [.presentation(presentationID)], delete: slideIDs.map { .slide($0) })
    }

    /// 드래그로 장표 순서를 바꿉니다. `slideID`를 `targetID` 자리로 옮깁니다.
    func moveSlide(_ slideID: UUID, before targetID: UUID, in presentationID: UUID) {
        guard slideID != targetID,
              let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let from = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }
        let slide = presentations[pIndex].slides.remove(at: from)
        let insertAt = presentations[pIndex].slides.firstIndex(where: { $0.id == targetID })
            ?? presentations[pIndex].slides.count
        presentations[pIndex].slides.insert(slide, at: insertAt)
        persist()
        track(save: [.presentation(presentationID)])
    }

    /// List의 onMove(오프셋 기반)로 장표 순서를 바꿉니다.
    func moveSlides(in presentationID: UUID, fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }) else { return }
        presentations[pIndex].slides.move(fromOffsets: source, toOffset: destination)
        persist()
        track(save: [.presentation(presentationID)])
    }

    /// 모서리를 수동으로 바꿔 다시 보정합니다. quad가 nil이면 보정 해제(원본 사용).
    func updateCorners(_ quad: Quad?, slideID: UUID, presentationID: UUID) async {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }

        let slide = presentations[pIndex].slides[sIndex]
        let directory = imagesDirectoryURL
        let updated = await Task.detached(priority: .userInitiated) {
            SlideFactory.reprocess(slide: slide, quad: quad, in: directory)
        }.value

        guard let updated,
              let pIdx = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIdx = presentations[pIdx].slides.firstIndex(where: { $0.id == slideID }) else { return }
        presentations[pIdx].slides[sIdx] = updated
        persist()
        track(save: [.slide(slideID)])
    }

    /// 장표를 시계 방향으로 90° 돌립니다. 원본 파일은 그대로 둡니다 (→ SlideFactory.rotate).
    func rotateSlide(_ slideID: UUID, presentationID: UUID) async {
        guard let slide = presentation(presentationID)?.slides.first(where: { $0.id == slideID }) else { return }
        let directory = imagesDirectoryURL
        let updated = await Task.detached(priority: .userInitiated) {
            SlideFactory.rotate(slide: slide, in: directory)
        }.value

        guard let updated,
              let pIdx = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIdx = presentations[pIdx].slides.firstIndex(where: { $0.id == slideID }) else { return }
        presentations[pIdx].slides[sIdx] = updated
        persist()
        track(save: [.slide(slideID)])
    }

    // MARK: - 가독성 보정

    /// 화면·공유·내보내기에 쓸 "보이는 이미지" 파일명. 가독성 보정이 켜져 있으면 보정본을 씁니다.
    func displayFile(for slide: Slide) -> String {
        slide.isEnhanced ? (slide.enhancedFile ?? slide.correctedFile) : slide.correctedFile
    }

    /// 가독성 보정을 켜거나 끕니다. 무거운 이미지 처리는 백그라운드에서 수행합니다.
    func setEnhanced(_ enabled: Bool, slideID: UUID, presentationID: UUID) async {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }

        let slide = presentations[pIndex].slides[sIndex]
        let directory = imagesDirectoryURL
        let updated = await Task.detached(priority: .userInitiated) {
            SlideFactory.setEnhancement(enabled, slide: slide, in: directory)
        }.value

        guard let updated,
              let pIdx = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIdx = presentations[pIdx].slides.firstIndex(where: { $0.id == slideID }) else { return }
        presentations[pIdx].slides[sIdx] = updated
        persist()
        track(save: [.slide(slideID)])
    }

    // MARK: - 태그

    /// 장표에 태그를 달거나 뗀다.
    func setTag(_ tag: String, on: Bool, slideID: UUID, presentationID: UUID) {
        guard let name = SlideTag.clean(tag),
              let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }
        var tags = presentations[pIndex].slides[sIndex].tags ?? []
        let had = tags.contains { SlideTag.same($0, name) }
        guard had != on else { return }
        if on {
            // 이미 쓰는 태그면 그 표기를 따른다("시험" 과 "시험 " 이 둘로 갈리지 않게).
            tags.append(allTags.first { SlideTag.same($0, name) } ?? name)
        } else {
            tags.removeAll { SlideTag.same($0, name) }
        }
        presentations[pIndex].slides[sIndex].tags = tags
        persist()
        track(save: [.slide(slideID)])
    }

    /// 모든 발표에서 쓰고 있는 태그. 많이 단 것부터.
    var allTags: [String] {
        SlideTag.ranked(tags: presentations.flatMap { ($0.ownTags ?? []) + $0.slides.flatMap { $0.tags ?? [] } })
    }

    // MARK: - 태그 날짜

    /// 태그에 건 날짜(예: "기말고사" → 12월 20일). 그 날까지 볼 장표라는 뜻이다.
    /// 이 기기에 적어 두고, iCloud 동기화가 켜져 있으면 다른 기기와도 맞춘다(`SyncRecordID.tagDates`).
    @Published private(set) var tagDates: [String: Date] = {
        let stored = UserDefaults.standard.dictionary(forKey: Store.tagDatesKey) as? [String: Double] ?? [:]
        return stored.mapValues(Date.init(timeIntervalSince1970:))
    }()
    private static let tagDatesKey = "tags.dates"

    func date(forTag tag: String) -> Date? { tagDates[SlideTag.key(tag)] }

    /// 태그에 날짜를 걸거나(nil 이면) 지운다.
    func setDate(_ date: Date?, forTag tag: String) {
        tagDates[SlideTag.key(tag)] = date
        saveTagDates()
        track(save: [.tagDates])
    }

    /// iCloud에서 받은 태그 날짜로 바꾼다(나중에 보낸 쪽이 이긴다).
    func applyTagDatesFromSync(_ dates: [String: Date]) {
        tagDates = dates
        saveTagDates()
    }

    private func saveTagDates() {
        UserDefaults.standard.set(tagDates.mapValues(\.timeIntervalSince1970), forKey: Self.tagDatesKey)
    }

    // MARK: - 녹음

    /// 촬영하며 녹음한 파일을 발표에 붙인다. 아직 초안이면 목록에 올린다(장표 없이 녹음만 한 강의도 남긴다).
    /// 장표 메모를 바꾼다. 앞뒤 공백만 남으면 메모를 지운다.
    func setMemo(_ memo: String, slideID: UUID, presentationID: UUID) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }) else { return }
        let trimmed = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        let newValue = trimmed.isEmpty ? nil : trimmed
        guard presentations[pIndex].slides[sIndex].memo != newValue else { return }
        presentations[pIndex].slides[sIndex].memo = newValue
        persist()
        track(save: [.slide(slideID)])
    }

    func addRecording(_ recording: Recording, to presentationID: UUID) {
        if var draft = drafts[presentationID] {
            draft.recordings = draft.allRecordings + [recording]
            drafts[presentationID] = draft
            promoteDraft(presentationID)
            return
        }
        guard let index = presentations.firstIndex(where: { $0.id == presentationID }) else {
            deleteFiles(of: recording)
            return
        }
        presentations[index].recordings = presentations[index].allRecordings + [recording]
        persist()
        track(save: [.presentation(presentationID), .recording(recording.id)])
    }

    func deleteRecording(_ recordingID: UUID, from presentationID: UUID) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let rIndex = presentations[pIndex].allRecordings.firstIndex(where: { $0.id == recordingID }) else { return }
        deleteFiles(of: presentations[pIndex].allRecordings[rIndex])
        presentations[pIndex].recordings?.remove(at: rIndex)
        persist()
        track(save: [.presentation(presentationID)], delete: [.recording(recordingID)])
    }

    func setTranscript(_ segments: [TranscriptSegment], locale: String, recordingID: UUID, presentationID: UUID) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let rIndex = presentations[pIndex].allRecordings.firstIndex(where: { $0.id == recordingID }) else { return }
        presentations[pIndex].recordings?[rIndex].transcript = segments
        presentations[pIndex].recordings?[rIndex].transcriptLocale = locale
        persist()
        track(save: [.recording(recordingID)])
    }

    /// 다른 앱에서 녹음한 파일을 이 발표의 녹음으로 들인다.
    /// 장표와 맞추려면 녹음이 시작된 때를 알아야 한다 — 파일에 적힌 녹음 시각이 장표를 찍은 때와 겹치면 그것을,
    /// 아니면 첫 장표를 찍은 때를 시작으로 본다. 원본은 그대로 두고 복사한다.
    func importRecording(from source: URL, into presentationID: UUID) async throws {
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let id = UUID()
        let file = "\(id.uuidString).\(ext)"
        let destination = audioURL(file)
        try fileManager.copyItem(at: source, to: destination)

        do {
            let asset = AVURLAsset(url: destination)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let slideTimes = presentation(presentationID)?.slides.map(\.createdAt).sorted() ?? []
            var startedAt = slideTimes.first ?? Date()
            if let item = try await asset.load(.creationDate), let date = try await item.load(.dateValue),
               slideTimes.contains(where: { $0 >= date && $0 <= date.addingTimeInterval(duration) }) {
                startedAt = date
            }
            addRecording(Recording(id: id, startedAt: startedAt, duration: duration, file: file), to: presentationID)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    // MARK: - AI 요약

    func setSummary(_ summary: PresentationSummary?, presentationID: UUID) {
        guard let index = presentations.firstIndex(where: { $0.id == presentationID }) else { return }
        presentations[index].summary = summary
        persist()
        track(save: [.presentation(presentationID)])
    }

    // MARK: - 공부하기

    func setStudyMark(_ mark: StudyMark, slideID: UUID, presentationID: UUID) {
        guard let pIndex = presentations.firstIndex(where: { $0.id == presentationID }),
              let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == slideID }),
              presentations[pIndex].slides[sIndex].studyMark != mark else { return }
        presentations[pIndex].slides[sIndex].studyMark = mark
        persist()
        track(save: [.slide(slideID)])
    }

    func setQuiz(_ quiz: [QuizCard], presentationID: UUID) {
        guard let index = presentations.firstIndex(where: { $0.id == presentationID }) else { return }
        presentations[index].quiz = quiz
        persist()
        track(save: [.presentation(presentationID)])
    }

    // MARK: - iCloud 동기화 반영

    /// iCloud에서 받은 변경을 반영한다. 동기화 대기열에는 다시 올리지 않는다.
    func applyFromSync(_ body: (inout [Presentation]) -> Void) {
        body(&presentations)
        persist()
    }

    /// 동기화로 사라진 장표의 이미지 파일을 지운다.
    func removeLocalFiles(of slide: Slide) { deleteFiles(of: slide) }

    /// 동기화로 사라진 녹음의 음성 파일을 지운다.
    func removeLocalFiles(of recording: Recording) { deleteFiles(of: recording) }

    /// 동기화를 처음 켰을 때 기존 데이터를 모두 올리기 위한 전체 레코드 id.
    var allRecordIDs: [SyncRecordID] {
        presentations.flatMap { recordIDs(of: $0) } + (tagDates.isEmpty ? [] : [.tagDates])
    }

    // MARK: - 이미지 파일

    func imageURL(_ fileName: String) -> URL {
        imagesDirectoryURL.appendingPathComponent(fileName)
    }

    /// 장표 그림. 화면을 다시 그릴 때마다 디스크에서 읽지 않게 메모리에 둔다.
    /// 같은 이름으로 덮어쓰는 일이 있어서(다시 펴기 · 보정 · iCloud 에서 받기) 열쇠에 고친 시각을 넣는다.
    func loadImage(_ fileName: String) -> UIImage? {
        let url = imageURL(fileName)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return nil }
        let key = "\(fileName)#\(modified.timeIntervalSinceReferenceDate)" as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let pixels = image.size.width * image.size.height * image.scale * image.scale
        imageCache.setObject(image, forKey: key, cost: Int(pixels) * 4)
        return image
    }

    private let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 * 1024 * 1024   // 펼친 그림 기준 120MB, 넘치면 오래된 것부터 버린다
        return cache
    }()

    func audioURL(_ fileName: String) -> URL {
        audioDirectoryURL.appendingPathComponent(fileName)
    }

    private func deleteFiles(of recording: Recording) {
        try? fileManager.removeItem(at: audioURL(recording.file))
    }

    private func deleteFiles(of slide: Slide) {
        var files = [slide.originalFile, slide.correctedFile, slide.thumbFile]
        if let enhancedFile = slide.enhancedFile { files.append(enhancedFile) }
        for file in files {
            try? fileManager.removeItem(at: imageURL(file))
        }
    }

    // MARK: - OCR 텍스트 검색

    /// 모든 발표의 장표를 대상으로 제목/메모/태그/인식 텍스트/받아쓴 말에서 검색합니다.
    func searchSlides(_ rawQuery: String) -> [SlideSearchResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        func matches(_ s: String) -> Bool { Self.matches(s, query) }

        var results: [SlideSearchResult] = []
        for presentation in presentations {
            let titleMatches = matches(presentation.title)
            for (index, slide) in presentation.slides.enumerated() {
                let ocr = slide.recognizedText ?? ""
                // 내 메모 → 태그 → 장표 글자 → 그 장표를 보여 주던 동안 한 말 순서로 찾는다.
                // 한 말은 녹음 속 장표를 다 훑어야 나와서(장표 수만큼) 앞에서 찾았으면 꺼내지 않는다.
                let tags = (slide.tags ?? []).joined(separator: " · ")
                var text = [slide.memo ?? "", tags, ocr].first(where: matches)
                if text == nil {
                    let spoken = presentation.transcriptText(for: slide) ?? ""
                    if matches(spoken) {
                        text = spoken
                    } else if titleMatches {
                        text = spoken.isEmpty ? Self.titleMatchText(ocr: ocr) : spoken
                    }
                }
                guard let text else { continue }
                results.append(
                    SlideSearchResult(
                        id: slide.id,
                        presentationID: presentation.id,
                        presentationTitle: presentation.title,
                        slideNumber: index + 1,
                        slide: slide,
                        snippet: Self.snippet(from: text, matching: query)
                    )
                )
            }
        }
        return results
    }

    /// 장표가 아직 없는 발표는 장표 결과에 나올 것이 없다 — 제목이 맞으면 발표째로 찾아 준다.
    static func emptyPresentations(_ presentations: [Presentation], matching rawQuery: String) -> [Presentation] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return presentations.filter { $0.slides.isEmpty && matches($0.title, query) }
    }

    /// 대소문자·악센트를 가리지 않는다(“etude” 로 “Étude” 를, “uber” 로 “Über” 를 찾는다).
    private static func matches(_ s: String, _ query: String) -> Bool {
        s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// 제목만 맞은 장표에 미리 보여 줄 글. 사용자 언어를 읽지 못하면(예: 그리스어) 인식 텍스트가 깨진 글자라 비운다.
    static func titleMatchText(ocr: String, readable: Bool = ImageProcessor.readsPrimaryLanguage) -> String {
        readable ? ocr : ""
    }

    /// 인식 텍스트에서 검색어 주변을 잘라 미리보기 문구를 만듭니다.
    private static func snippet(from text: String, matching query: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let range = flat.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(flat.prefix(60))
        }
        let start = flat.index(range.lowerBound, offsetBy: -25, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(range.upperBound, offsetBy: 40, limitedBy: flat.endIndex) ?? flat.endIndex
        var s = String(flat[start..<end]).trimmingCharacters(in: .whitespaces)
        if start != flat.startIndex { s = "…" + s }
        if end != flat.endIndex { s += "…" }
        return s
    }

    /// 기존 데이터 중 아직 OCR을 돌리지 않은 장표(recognizedText == nil)를 백그라운드에서 인식합니다.
    private func backfillOCR() {
        let pending: [(pID: UUID, sID: UUID, file: String)] = presentations.flatMap { presentation in
            presentation.slides
                .filter { $0.recognizedText == nil }
                .map { (presentation.id, $0.id, $0.correctedFile) }
        }
        guard !pending.isEmpty else { return }
        let directory = imagesDirectoryURL

        // 열 장씩 읽어 한 번에 적는다 — 장마다 저장하면 장표 수만큼 store.json 을 통째로 다시 쓴다.
        Task.detached(priority: .utility) { [weak self] in
            for start in stride(from: 0, to: pending.count, by: 10) {
                let found: [RecognizedText] = pending[start..<min(start + 10, pending.count)].compactMap { item in
                    let url = directory.appendingPathComponent(item.file)
                    guard let image = UIImage(contentsOfFile: url.path) else { return nil }
                    return RecognizedText(presentationID: item.pID, slideID: item.sID,
                                          text: ImageProcessor.recognizeText(in: image))
                }
                guard let self else { return }
                await self.setRecognizedTexts(found)
            }
        }
    }

    private struct RecognizedText: Sendable {
        let presentationID: UUID
        let slideID: UUID
        let text: String
    }

    private func setRecognizedTexts(_ found: [RecognizedText]) {
        var saved: [SyncRecordID] = []
        for item in found {
            guard let pIndex = presentations.firstIndex(where: { $0.id == item.presentationID }),
                  let sIndex = presentations[pIndex].slides.firstIndex(where: { $0.id == item.slideID }) else { continue }
            presentations[pIndex].slides[sIndex].recognizedText = item.text
            saved.append(.slide(item.slideID))
        }
        guard !saved.isEmpty else { return }
        persist()
        track(save: saved)
    }
}

/// 텍스트 검색 결과 한 건 (장표 하나).
struct SlideSearchResult: Identifiable {
    let id: UUID
    let presentationID: UUID
    let presentationTitle: String
    let slideNumber: Int
    let slide: Slide
    let snippet: String
}
