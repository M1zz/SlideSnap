//
//  DuplicateSlidesTests.swift
//  SlideSnapTests
//
//  **겹친 장표 판정.** 같은 장표를 두 번 찍은 것만 묶고, 같은 틀의 다른 장표는 묶지 않는다.
//

import XCTest
@testable import SlideSnap

final class DuplicateSlidesTests: XCTestCase {

    private func slide(_ text: String?, fill: Float = 0, bump: Float = 0,
                       sharpness: Double = 100, memo: Bool = false) -> DuplicateSlides.Features {
        // 지문: 한쪽 절반만 밝은 그림에 bump 만큼 차이를 준다.
        let count = DuplicateSlides.signatureEdge * DuplicateSlides.signatureEdge
        let signature = (0..<count).map { $0 < count / 2 ? fill + bump : -fill }
        return .init(id: UUID(), words: DuplicateSlides.words(in: text),
                     signature: signature, sharpness: sharpness, hasMemo: memo)
    }

    private let paging = "Virtual memory paging page table TLB miss frame swap"

    func test_같은_글자의_장표는_묶인다() {
        let a = slide(paging, fill: 40)
        let b = slide(paging + " ", fill: 40, bump: 3)   // 다시 찍어 그림이 조금 다르다
        XCTAssertEqual(DuplicateSlides.groups([a, b]).map(\.slideIDs), [[a.id, b.id]])
    }

    func test_같은_틀_다른_글자는_묶이지_않는다() {
        let a = slide(paging, fill: 40)
        let b = slide("Process scheduling round robin priority queue context switch", fill: 40)
        XCTAssertTrue(DuplicateSlides.groups([a, b]).isEmpty)
    }

    func test_글자가_같아도_그림이_크게_다르면_묶이지_않는다() {
        let a = slide(paging, fill: 40)
        let b = slide(paging, fill: 40, bump: 120)
        XCTAssertTrue(DuplicateSlides.groups([a, b]).isEmpty)
    }

    func test_글자가_없으면_그림이_거의_같을_때만_묶인다() {
        let a = slide(nil, fill: 40)
        let near = slide(nil, fill: 40, bump: 4)
        let far = slide(nil, fill: 40, bump: 30)
        XCTAssertEqual(DuplicateSlides.groups([a, near, far]).map(\.slideIDs), [[a.id, near.id]])
    }

    func test_한쪽만_글자가_있으면_다른_장표다() {
        XCTAssertTrue(DuplicateSlides.groups([slide(paging, fill: 40), slide(nil, fill: 40)]).isEmpty)
    }

    func test_남길_장표는_메모가_먼저_그다음_또렷한_것() {
        let blurry = slide(paging, fill: 40, sharpness: 50)
        let sharp = slide(paging, fill: 40, sharpness: 300)
        XCTAssertEqual(DuplicateSlides.groups([blurry, sharp]).first?.keep, sharp.id)

        let noted = slide(paging, fill: 40, sharpness: 50, memo: true)
        XCTAssertEqual(DuplicateSlides.groups([noted, sharp]).first?.keep, noted.id)
    }

    func test_낱말은_두_글자_이상만_소문자로() {
        XCTAssertEqual(DuplicateSlides.words(in: "A TLB-miss, 페이지 3"), ["tlb", "miss", "페이지"])
    }
}
