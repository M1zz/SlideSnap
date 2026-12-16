import XCTest
@testable import SlideScanning

/// 강의실에서 실제로 찍은 사진 두 장(TV 가 나무 수납장 칸에 들어가 있다)에서 Vision 이 내놓은 후보로 시험한다.
/// 좌표는 1024×768 로 줄인 사진의 픽셀 — 예전 규칙(가장 큰 네모)은 수납장을 골랐고,
/// 크기가 비슷한 두 테두리가 번갈아 1등이 되어 잠기지 않았다(자동 촬영이 안 됨).
final class ScreenDetectorTests: XCTestCase {

    private func q(_ pts: [(CGFloat, CGFloat)]) -> Quad {
        let p = pts.map { CGPoint(x: $0.0 / 1024, y: $0.1 / 768) }
        return Quad(topLeft: p[0], topRight: p[1], bottomRight: p[2], bottomLeft: p[3])
    }

    private let aspect: CGFloat = 4.0 / 3.0

    // 밝은 장표: 수납장 전체 · TV 칸 · 화면 · 장표 속 그림
    private lazy var cabinet = q([(273, 305), (633, 260), (618, 637), (277, 631)])
    private lazy var niche = q([(285, 306), (635, 259), (647, 530), (286, 538)])
    private lazy var screen = q([(304, 317), (619, 278), (629, 501), (309, 511)])
    private lazy var picture = q([(479, 353), (577, 343), (585, 425), (475, 438)])
    private lazy var brightDocument = q([(305, 315), (618, 276), (632, 501), (312, 510)])

    func testBrightSlidePicksScreenNotCabinet() {
        let picked = ScreenDetector.pick(rects: [cabinet, niche, screen, picture], document: brightDocument, aspect: aspect)
        XCTAssertEqual(picked, screen)
    }

    func testCabinetIsNotScreenShaped() {
        XCTAssertFalse(ScreenDetector.screenRatio.contains(ScreenDetector.ratio(of: cabinet, aspect: aspect)))
        XCTAssertTrue(ScreenDetector.screenRatio.contains(ScreenDetector.ratio(of: screen, aspect: aspect)))
    }

    /// 프레임마다 후보 순서 · 개수가 달라도 같은 화면을 고른다(테두리가 뛰지 않아야 잠긴다).
    func testPickIsStableAcrossFrames() {
        let frames: [[Quad]] = [
            [cabinet, niche, screen],
            [niche, cabinet, screen, picture],
            [screen, cabinet],
            [cabinet, screen, niche],
        ]
        var previous: Quad?
        for rects in frames {
            let picked = ScreenDetector.pick(rects: rects, document: brightDocument, aspect: aspect, previous: previous)
            XCTAssertEqual(picked, screen)
            previous = picked
        }
    }

    // 어두운 장표: 수납장 · TV 칸(화면 + 사운드바) · 장표 속 카드 묶음. 검은 TV 테두리는 원본에서 안 잡힌다.
    private lazy var darkCabinet = q([(124, 246), (567, 201), (580, 656), (119, 644)])
    private lazy var darkNiche = q([(138, 259), (570, 216), (573, 535), (138, 538)])
    private lazy var cardGrid = q([(182, 318), (530, 292), (536, 472), (178, 483)])
    private lazy var darkDocument = q([(177, 276), (533, 300), (533, 462), (184, 474)])

    /// 카드 묶음만 자르면 장표 제목이 빠진다 — 장표 전체를 감싸는 네모를 고른다.
    func testDarkSlideKeepsWholeSlide() {
        let picked = ScreenDetector.pick(rects: [darkCabinet, darkNiche, cardGrid], document: darkDocument, aspect: aspect)
        XCTAssertEqual(picked, darkNiche)
    }

    /// 그림자를 밝힌 사본에서 TV 화면 자체가 잡히면 그것을 고른다(칸보다 작고 장표를 다 감싼다).
    func testDarkSlidePrefersTVWhenFound() {
        let tv = q([(167, 257), (569, 217), (574, 501), (168, 499)])
        let picked = ScreenDetector.pick(rects: [darkCabinet, darkNiche, cardGrid, tv], document: darkDocument, aspect: aspect)
        XCTAssertEqual(picked, tv)
    }

    /// 문서 감지가 없으면 화면처럼 생긴 것 가운데 가장 큰 것, 화면처럼 생긴 것도 없으면 예전처럼 가장 큰 네모.
    func testFallbacks() {
        XCTAssertEqual(ScreenDetector.pick(rects: [cabinet, niche, screen], document: nil, aspect: aspect), niche)
        let paper = q([(300, 100), (600, 100), (600, 700), (300, 700)])   // 세로로 긴 종이
        XCTAssertEqual(ScreenDetector.pick(rects: [paper], document: nil, aspect: aspect), paper)
        XCTAssertNil(ScreenDetector.pick(rects: [], document: nil, aspect: aspect))
    }

    // MARK: - 장표를 눌러 고르기

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 1024, y: y / 768) }

    /// 화면을 누르면 그 점을 담은 것 가운데서 고른다 — 문서 감지가 없어도 수납장 · TV 칸이 아니라 화면.
    func testTapInsideScreenPicksScreen() {
        let picked = ScreenDetector.pick(rects: [cabinet, niche, screen], document: nil, aspect: aspect, anchor: pt(450, 400))
        XCTAssertEqual(picked, niche, "문서 감지가 없으면 누른 점을 담은 화면 모양 가운데 가장 큰 것")
        let withDocument = ScreenDetector.pick(rects: [cabinet, niche, screen], document: brightDocument, aspect: aspect, anchor: pt(450, 400))
        XCTAssertEqual(withDocument, screen)
    }

    /// 장표 제목(카드 묶음 바깥)을 누르면 카드 묶음은 후보에서 빠진다.
    func testTapOnTitleExcludesCardGrid() {
        let picked = ScreenDetector.pick(rects: [darkCabinet, darkNiche, cardGrid], document: nil, aspect: aspect, anchor: pt(250, 290))
        XCTAssertEqual(picked, darkNiche)
    }

    /// 누른 곳을 담은 네모가 없으면 엉뚱한 곳을 잡지 않는다.
    func testTapOutsideEverythingPicksNothing() {
        XCTAssertNil(ScreenDetector.pick(rects: [screen, niche], document: brightDocument, aspect: aspect, anchor: pt(900, 100)))
    }

    /// 네모는 못 찾았지만 문서 감지가 누른 곳을 담으면 그것을 쓴다.
    func testTapFallsBackToDocument() {
        XCTAssertEqual(ScreenDetector.pick(rects: [], document: brightDocument, aspect: aspect, anchor: pt(450, 400)), brightDocument)
    }

    // MARK: - 읽기 힘든지

    func testLegibility() {
        // 뒷자리에서 무음(동영상 화면)으로: 장표 폭 1250px, 글줄 18px
        XCTAssertTrue(CaptureLegibility(slideWidth: 1250, lineHeight: 18).isHardToRead)
        // 고화질 사진으로 다시: 장표 폭 1770px, 글줄 26px
        XCTAssertFalse(CaptureLegibility(slideWidth: 1770, lineHeight: 26).isHardToRead)
        // 글자 없는 장표는 폭으로만 본다
        XCTAssertTrue(CaptureLegibility(slideWidth: 900, lineHeight: nil).isHardToRead)
        XCTAssertFalse(CaptureLegibility(slideWidth: 2400, lineHeight: nil).isHardToRead)
    }
}
