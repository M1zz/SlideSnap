import XCTest
@testable import SlideSnap
import SlideScanning

/// 글자 인식이 못 읽는 언어에서는 깨진 인식 텍스트를 검색 결과에 보여 주지 않는다.
@MainActor
final class SearchSnippetTests: XCTestCase {

    func test_제목만_맞으면_읽을_수_있는_언어에서만_인식_텍스트를_보여_준다() {
        XCTAssertEqual(Store.titleMatchText(ocr: "Interview prep", readable: true), "Interview prep")
        XCTAssertEqual(Store.titleMatchText(ocr: "Npoeroluaoia", readable: false), "")
    }

    func test_그리스어는_읽지_못하고_다른_언어는_읽는다() {
        XCTAssertNil(ImageProcessor.recognitionLanguage(for: "el-GR"))
        XCTAssertEqual(ImageProcessor.recognitionLanguage(for: "ko"), "ko-KR")
        XCTAssertEqual(ImageProcessor.recognitionLanguage(for: "en-KR"), "en-US")
        XCTAssertEqual(ImageProcessor.recognitionLanguage(for: "zh-TW"), "zh-Hant")
        XCTAssertEqual(ImageProcessor.recognitionLanguage(for: "zh-Hans-CN"), "zh-Hans")
    }
}
