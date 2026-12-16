import XCTest
@testable import SlideSnap
import SlideSnapModels

final class SlideTagTests: XCTestCase {

    private func slide(_ tags: [String]?) -> Slide {
        var slide = Slide(id: UUID(), createdAt: Date(), originalFile: "o", correctedFile: "c", thumbFile: "t",
                          corners: nil, autoDetected: false)
        slide.tags = tags
        return slide
    }

    func test_이름을_다듬는다() {
        XCTAssertEqual(SlideTag.clean("  시험문제 \n"), "시험문제")
        XCTAssertNil(SlideTag.clean("   "))
        XCTAssertEqual(SlideTag.clean(String(repeating: "가", count: 50))?.count, 30)
    }

    func test_태그_날짜까지_남은_날을_센다() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 23))!
        let exam = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
        XCTAssertEqual(SlideTag.daysLeft(until: exam, from: now), 8)
        XCTAssertEqual(SlideTag.daysLeft(until: now, from: now), 0)
        XCTAssertNotNil(SlideTag.dueLabel(now, from: now))
        XCTAssertNil(SlideTag.dueLabel(now, from: exam))
        XCTAssertEqual(SlideTag.key("Éxam"), SlideTag.key("exam"))
    }

    func test_발표에_단_태그는_장표_태그와_따로다() {
        var presentation = Presentation(id: UUID(), title: "운영체제", createdAt: Date(), slides: [slide(["시험문제"])])
        XCTAssertFalse(presentation.isFavorite)
        presentation.ownTags = ["기말고사", SlideTag.star]
        XCTAssertTrue(presentation.isFavorite)
        XCTAssertTrue(presentation.hasOwnTag("기말고사"))
        XCTAssertEqual(presentation.tags, ["시험문제"])
        XCTAssertEqual(SlideTag.ranked(tags: ["b", "a", "B"]), ["b", "a"])
    }

    func test_즐겨찾기는_태그로_달린다() {
        XCTAssertEqual(SlideTag.clean(SlideTag.star), SlideTag.star)
        XCTAssertTrue(slide(["시험문제", SlideTag.star]).hasTag(SlideTag.star))
        XCTAssertFalse(slide(["시험문제"]).hasTag(SlideTag.star))
    }

    func test_대소문자가_달라도_같은_태그다() {
        XCTAssertTrue(slide(["Exam"]).hasTag("exam"))
        XCTAssertFalse(slide(nil).hasTag("exam"))
    }

    func test_많이_단_태그가_앞에_온다() {
        let slides = [slide(["중요"]), slide(["시험문제", "중요"]), slide(["시험문제"]), slide(["시험문제"]), slide([])]
        XCTAssertEqual(SlideTag.ranked(slides), ["시험문제", "중요"])
    }

    func test_태그는_Pro_에서_열린다() {
        XCTAssertEqual(ProFeature.tags.tier, .pro)
    }

    func test_태그를_모르는_옛_저장_파일도_읽는다() throws {
        let old = #"{"id":"\#(UUID().uuidString)","createdAt":0,"originalFile":"o","correctedFile":"c","thumbFile":"t","autoDetected":false}"#
        let slide = try JSONDecoder().decode(Slide.self, from: Data(old.utf8))
        XCTAssertNil(slide.tags)
        XCTAssertEqual(slide.quarterTurns, 0)
    }
}
