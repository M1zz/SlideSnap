import XCTest
@testable import SlideSnap
import SlideSnapModels

/// Siri · 단축어 '발표 글자 가져오기' 가 돌려주는 글.
final class SlideIntentTextTests: XCTestCase {

    private func slide(memo: String?, text: String?) -> Slide {
        var slide = Slide(id: UUID(), createdAt: Date(), originalFile: "o", correctedFile: "c", thumbFile: "t",
                          corners: nil, autoDetected: false, recognizedText: text)
        slide.memo = memo
        return slide
    }

    func test_제목_다음에_장표마다_번호와_메모_글자를_잇는다() {
        let presentation = Presentation(id: UUID(), title: "운영체제 3주차", createdAt: Date(), slides: [
            slide(memo: "시험에 나옴", text: "프로세스와 스레드"),
            slide(memo: nil, text: "  "),
            slide(memo: nil, text: "교착 상태")
        ])
        XCTAssertEqual(SlideLibrary.text(of: presentation),
                       "운영체제 3주차\n\n[1]\n시험에 나옴\n프로세스와 스레드\n\n[3]\n교착 상태")
    }

    func test_글자가_없으면_제목만() {
        let presentation = Presentation(id: UUID(), title: "빈 발표", createdAt: Date(), slides: [slide(memo: "", text: nil)])
        XCTAssertEqual(SlideLibrary.text(of: presentation), "빈 발표")
    }
}
