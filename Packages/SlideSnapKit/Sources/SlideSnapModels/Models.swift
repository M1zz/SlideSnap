import Foundation
import CoreGraphics
@_exported import SlideScanning
@_exported import Transcription

/// 촬영한 장표 한 장
public struct Slide: Identifiable, Codable, Equatable {
    public init(id: UUID, createdAt: Date, originalFile: String, correctedFile: String, thumbFile: String, corners: Quad? = nil, autoDetected: Bool, recognizedText: String? = nil, enhanced: Bool? = nil, enhancedFile: String? = nil, memo: String? = nil, studyMark: StudyMark? = nil, rotation: Int? = nil, tags: [String]? = nil, focal: Double? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.originalFile = originalFile
        self.correctedFile = correctedFile
        self.thumbFile = thumbFile
        self.corners = corners
        self.autoDetected = autoDetected
        self.recognizedText = recognizedText
        self.enhanced = enhanced
        self.enhancedFile = enhancedFile
        self.memo = memo
        self.studyMark = studyMark
        self.rotation = rotation
        self.tags = tags
        self.focal = focal
    }

    public let id: UUID
    public var createdAt: Date
    /// 원본 사진 파일명 (Images 디렉터리 기준)
    public var originalFile: String
    /// 원근 보정된 사진 파일명
    public var correctedFile: String
    /// 그리드용 썸네일 파일명
    public var thumbFile: String
    /// 보정에 사용된 모서리 좌표 (nil이면 보정 없이 원본 그대로).
    /// `rotation` 만큼 돌려 바로 세운 원본 기준이다.
    public var corners: Quad?
    /// 자동 감지로 보정되었는지 여부
    public var autoDetected: Bool
    /// OCR로 인식한 장표 텍스트. nil = 아직 인식 전(기존 데이터), "" = 인식했으나 글자 없음.
    public var recognizedText: String?
    /// 가독성 보정(대비·그림자 보정)을 적용했는지 여부. nil/false = 미적용(기존 데이터 호환).
    public var enhanced: Bool?
    /// 가독성 보정본 파일명. 보정을 켰을 때 생성됩니다.
    public var enhancedFile: String?
    /// 사용자가 이 장표에 남긴 메모. nil = 메모 없음.
    public var memo: String?
    /// 공부하기에서 고른 표시. nil = 아직 공부하지 않음.
    public var studyMark: StudyMark?
    /// 사용자가 돌린 횟수(시계 방향 90° 단위, 0...3). nil = 돌린 적 없음(기존 데이터 호환).
    /// 원본 파일은 찍힌 그대로 두고 이 값만 적는다 — 보정본 · 썸네일은 돌린 방향으로 다시 만든다.
    public var rotation: Int?

    /// 사용자가 단 태그(예: "시험문제"). nil = 단 적 없음, [] = 모두 뗌.
    public var tags: [String]?

    /// 찍은 렌즈의 초점 거리(사진 긴 변 = 1, 확대 배율 포함). 모서리를 고쳐 다시 펼 때도 같은 비율로 펴려고 적어 둔다.
    /// nil = 모름(가져온 사진 · 기존 데이터) — 아이폰 기본 렌즈 값으로 편다.
    public var focal: Double?

    /// 원본을 바로 세우려면 시계 방향으로 몇 번 돌려야 하는지(0...3).
    public var quarterTurns: Int { (((rotation ?? 0) % 4) + 4) % 4 }

    /// 가독성 보정이 켜져 있는지.
    public var isEnhanced: Bool { enhanced == true && enhancedFile != nil }
}

/// 공부하기에서 장표 한 장에 남기는 표시.
public enum StudyMark: String, Codable, Sendable {
    /// 알았어요
    case known
    /// 다시 볼래요
    case review
}

/// 장표 한 장으로 만든 복습 문제 하나.
public struct QuizCard: Codable, Equatable, Sendable {
    public init(slideID: UUID, question: String, answer: String) {
        self.slideID = slideID
        self.question = question
        self.answer = answer
    }

    public var slideID: UUID
    public var question: String
    public var answer: String
}

/// 촬영하면서 녹음한 음성 파일 하나.
/// 장표의 `createdAt`이 `startedAt ..< startedAt + duration` 안에 있으면 그 장표를 찍던 순간의 소리가 여기 들어 있다.
public struct Recording: Identifiable, Codable, Equatable {
    public init(id: UUID, startedAt: Date, duration: TimeInterval, file: String, transcript: [TranscriptSegment]? = nil, transcriptLocale: String? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.duration = duration
        self.file = file
        self.transcript = transcript
        self.transcriptLocale = transcriptLocale
    }

    public let id: UUID
    public var startedAt: Date
    public var duration: TimeInterval
    /// 음성 파일명 (Audio 디렉터리 기준)
    public var file: String
    /// 받아쓰기 결과. nil = 아직 받아쓰지 않음.
    public var transcript: [TranscriptSegment]?
    /// 받아쓰기에 쓴 언어 (예: "ko-KR")
    public var transcriptLocale: String?

    public var endedAt: Date { startedAt.addingTimeInterval(duration) }

    /// 해당 시각이 이 녹음 구간 안인지. 처리 지연을 감안해 끝을 조금 넉넉히 본다.
    public func covers(_ date: Date) -> Bool {
        date >= startedAt.addingTimeInterval(-1) && date <= endedAt.addingTimeInterval(1)
    }

    /// 녹음 안에서의 위치(초)
    public func offset(of date: Date) -> TimeInterval {
        min(max(0, date.timeIntervalSince(startedAt)), duration)
    }
}

/// AI가 만든 발표 요약.
public struct PresentationSummary: Codable, Equatable {
    public init(overview: String, keyPoints: [String], keywords: [String], generatedAt: Date) {
        self.overview = overview
        self.keyPoints = keyPoints
        self.keywords = keywords
        self.generatedAt = generatedAt
    }

    public var overview: String
    public var keyPoints: [String]
    public var keywords: [String]
    public var generatedAt: Date
}

/// 발표(세션) 하나 — 장표들이 순서대로 담긴다
public struct Presentation: Identifiable, Codable, Equatable {
    public init(id: UUID, title: String, createdAt: Date, slides: [Slide], recordings: [Recording]? = nil, summary: PresentationSummary? = nil, quiz: [QuizCard]? = nil, ownTags: [String]? = nil) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.slides = slides
        self.recordings = recordings
        self.summary = summary
        self.quiz = quiz
        self.ownTags = ownTags
    }

    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var slides: [Slide]
    /// 촬영하며 녹음한 음성들 (nil/빈 배열 = 녹음 없음, 기존 데이터 호환)
    public var recordings: [Recording]?
    /// AI 요약 (nil = 아직 만들지 않음)
    public var summary: PresentationSummary?
    /// AI가 장표마다 만든 복습 문제 (nil = 아직 만들지 않음)
    public var quiz: [QuizCard]?
    /// 발표 자체에 단 태그(예: "기말고사"). 장표에 단 태그와는 따로다. nil = 단 적 없음.
    public var ownTags: [String]?

    public func hasOwnTag(_ tag: String) -> Bool {
        ownTags?.contains { SlideTag.same($0, tag) } ?? false
    }

    /// 즐겨찾기한 발표인가 — 발표에 단 별표 태그다.
    public var isFavorite: Bool { hasOwnTag(SlideTag.star) }

    /// 이 장표의 복습 문제.
    public func quizCard(for slideID: UUID) -> QuizCard? {
        quiz?.first { $0.slideID == slideID }
    }

    public var allRecordings: [Recording] { recordings ?? [] }

    /// 이 발표의 장표에 달린 태그. 많이 단 것부터, 같으면 이름순.
    public var tags: [String] { SlideTag.ranked(slides) }

    /// 장표를 찍던 순간이 담긴 녹음과 그 안의 위치.
    public func audioPosition(for slide: Slide) -> (recording: Recording, offset: TimeInterval)? {
        guard let recording = allRecordings.first(where: { $0.covers(slide.createdAt) }) else { return nil }
        return (recording, recording.offset(of: slide.createdAt))
    }

    /// 녹음 안에서 이 장표가 차지하는 구간(초).
    /// 이 장표를 찍은 때부터 같은 녹음 안에서 다음으로 찍은 장표 직전까지. 녹음 속 첫 장표는 녹음 시작부터 잡는다.
    public func audioRange(for slide: Slide) -> (recording: Recording, range: ClosedRange<TimeInterval>)? {
        guard let (recording, offset) = audioPosition(for: slide) else { return nil }
        let times = slides
            .filter { recording.covers($0.createdAt) }
            .map { recording.offset(of: $0.createdAt) }
            .sorted()
        let isFirst = times.first.map { offset <= $0 } ?? true
        let start = isFirst ? 0 : offset
        let end = times.first(where: { $0 > offset }) ?? recording.duration
        return (recording, start...max(start, end))
    }

    /// 이 장표를 보여 주던 동안 녹음에서 받아쓴 말.
    public func transcriptText(for slide: Slide) -> String? {
        guard let (recording, range) = audioRange(for: slide),
              let segments = recording.transcript else { return nil }
        let text = segments
            .filter { range.contains(($0.start + $0.end) / 2) }
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// 녹음 위치(초)에 해당하는 장표 id. 재생 중 장표를 따라 넘길 때 쓴다.
    public func slideID(at time: TimeInterval, in recording: Recording) -> UUID? {
        let candidates = slides
            .filter { recording.covers($0.createdAt) }
            .map { (id: $0.id, t: recording.offset(of: $0.createdAt)) }
            .sorted { $0.t < $1.t }
        guard let first = candidates.first else { return nil }
        return candidates.last(where: { $0.t <= time })?.id ?? first.id
    }
}

/// 장표 태그. 따로 목록을 두지 않는다 — 어느 장표에든 달려 있는 이름이 곧 태그 목록이다.
public enum SlideTag {
    /// 즐겨찾기 — 별표 한 번으로 다는 태그. 태그와 같은 길(모아 보기 · 동기화 · 표시)을 그대로 쓴다.
    /// 언어를 타지 않게 이름 대신 기호로 둔다.
    public static let star = "★"

    /// 앞뒤 공백을 떼고 한 줄로 만든다. 빈 이름이면 nil.
    public static func clean(_ raw: String) -> String? {
        let name = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : String(name.prefix(30))
    }

    /// 같은 태그인지. 대소문자 · 악센트는 가리지 않는다.
    public static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// 태그 날짜를 찾는 열쇠 — `same` 과 같은 기준으로 접은 이름.
    public static func key(_ tag: String) -> String {
        tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// 오늘부터 그 날까지 남은 날 수. 그 날이면 0, 지났으면 음수.
    public static func daysLeft(until date: Date, from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// 태그 옆에 적는 남은 날("오늘" · "내일" · "8일 후"). 지난 날짜면 nil.
    public static func dueLabel(_ date: Date, from now: Date = .now) -> String? {
        let days = daysLeft(until: date, from: now)
        guard days >= 0 else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(from: DateComponents(day: days))
    }

    /// 장표들에 달린 태그를 많이 단 것부터, 같으면 이름순으로.
    public static func ranked(_ slides: some Sequence<Slide>) -> [String] {
        ranked(tags: slides.flatMap { $0.tags ?? [] })
    }

    /// 태그들을 많이 쓴 것부터, 같으면 이름순으로.
    public static func ranked(tags: some Sequence<String>) -> [String] {
        var counts: [(name: String, count: Int)] = []
        for tag in tags {
            if let index = counts.firstIndex(where: { same($0.name, tag) }) {
                counts[index].count += 1
            } else {
                counts.append((tag, 1))
            }
        }
        return counts
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.name)
    }
}

extension Slide {
    public func hasTag(_ tag: String) -> Bool {
        tags?.contains { SlideTag.same($0, tag) } ?? false
    }
}
