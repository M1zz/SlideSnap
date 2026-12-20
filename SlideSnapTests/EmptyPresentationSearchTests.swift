import XCTest
@testable import SlideSnap
import SlideSnapModels

/// 목록에 있는 발표는 장표가 아직 없어도 제목으로 찾아진다 — 장표 결과만 세면 "결과 없음" 이 된다.
@MainActor
final class EmptyPresentationSearchTests: XCTestCase {

    private func deck(_ title: String) -> Presentation {
        Presentation(id: UUID(), title: title, createdAt: Date(), slides: [])
    }

    func test_빈_발표를_제목으로_찾는다() {
        let decks = [deck("운영체제 3주차"), deck("Étude")]
        XCTAssertEqual(Store.emptyPresentations(decks, matching: " 운영체제 ").map(\.title), ["운영체제 3주차"])
        XCTAssertEqual(Store.emptyPresentations(decks, matching: "etude").map(\.title), ["Étude"])
        XCTAssertTrue(Store.emptyPresentations(decks, matching: "회계").isEmpty)
        XCTAssertTrue(Store.emptyPresentations(decks, matching: "  ").isEmpty)
    }
}
