import XCTest
@testable import SlideSnap
import SlideSnapModels

/// 'Siri와 단축어' 화면의 단축어 이름이 한국어 화면에서 영어로 새지 않는가.
/// 이름의 번역은 앱 타겟의 Localizable.xcstrings 에 있다 — 한국어 줄이 빠지면 영어 키가 그대로 보인다.
final class ShortcutTitleLocalizationTests: XCTestCase {

    func test_단축어_이름이_모두_한국어로_있다() throws {
        // 시험은 앱 안에서 돈다 — Bundle.main 이 앱 번들이다.
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ko", ofType: "lproj"), "ko.lproj 가 없다")
        let ko = try XCTUnwrap(Bundle(path: path))
        for title in ["Capture Slides", "Find Slides", "Get Slide Text", "Make PDF"] {
            let value = ko.localizedString(forKey: title, value: nil, table: nil)
            XCTAssertNotEqual(value, title, "\(title) 의 한국어 이름이 없다")
        }
    }
}
