import XCTest

/// 발표를 만들고 · 고치고 · 지우는 일과, 그것이 다시 켠 뒤에도 남는지.
final class QADeckTests: QACase {
    func testCreateDeck_survivesRelaunch_thenDelete_staysDeleted() {
        Ko.launch(app); Ko.purge(app)
        let name = uniq("C")
        XCTAssertTrue(Ko.createDeck(app, name), "빈 발표 만들기가 막혔다")
        XCTAssertTrue(Ko.tile(app, name).waitForExistence(timeout: 5), "만든 발표가 목록에 없다")
        app = Ko.relaunch(app)
        XCTAssertTrue(Ko.tile(app, name).waitForExistence(timeout: 5), "다시 켠 뒤 만든 발표가 목록에 없다")
        Ko.deleteDeck(app, name)
        XCTAssertFalse(Ko.tile(app, name).exists, "삭제했는데 목록에 남아 있다")
        app = Ko.relaunch(app)
        XCTAssertFalse(Ko.tile(app, name).waitForExistence(timeout: 3), "삭제한 발표가 다시 켠 뒤 되살아났다")
    }

    func testRenameDeck_survivesRelaunch() {
        Ko.launch(app); Ko.purge(app)
        let name = uniq("R"), renamed = name + "x"
        XCTAssertTrue(Ko.createDeck(app, name))
        Ko.openDeck(app, name)
        Ko.menu(app, "이름 변경")
        let alert = app.alerts["발표 제목 수정"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "제목 수정 창이 안 뜬다")
        Ko.clearAndType(app, app.textFields.firstMatch, renamed)
        app.buttons["저장"].tap()
        XCTAssertTrue(app.navigationBars[renamed].waitForExistence(timeout: 5), "저장했는데 발표 화면 제목이 안 바뀐다")
        app = Ko.relaunch(app)
        XCTAssertTrue(Ko.tile(app, renamed).waitForExistence(timeout: 5), "다시 켠 뒤 바꾼 이름이 목록에 없다")
        XCTAssertFalse(Ko.tile(app, name).exists, "다시 켠 뒤 옛 이름이 남아 있다")
        Ko.purge(app)
    }

    /// 장표가 든 발표를 제목으로 찾는다.
    func testSearchFindsDeckByTitle() {
        Ko.launch(app); Ko.purge(app)
        let name = uniq("S"), other = uniq("Z")
        XCTAssertTrue(Ko.createDeck(app, name))
        XCTAssertTrue(Ko.createDeck(app, other))
        Ko.openDeck(app, name); Ko.capture(app, deck: name)
        Ko.openDeck(app, other); Ko.capture(app, deck: other)
        Ko.home(app)
        app.searchFields.firstMatch.tap()
        app.typeText(name)
        // 결과 줄은 단추다("결과 없음" 글은 단추가 아니다).
        let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6), "장표가 든 발표를 제목으로 검색했는데 결과에 없다")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", other)).firstMatch.exists, "검색어와 상관없는 발표가 결과에 보인다")
        app.buttons["닫기"].firstMatch.tap()
        Ko.purge(app)
    }

    /// 장표가 아직 없는 빈 발표도 제목으로 찾아지는가.
    func testSearchFindsEmptyDeckByTitle() {
        Ko.launch(app); Ko.purge(app)
        let name = uniq("E")
        XCTAssertTrue(Ko.createDeck(app, name))
        XCTAssertTrue(Ko.tile(app, name).waitForExistence(timeout: 5), "만든 발표가 목록에 없다")
        app.searchFields.firstMatch.tap()
        app.typeText(name)
        let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        let found = hit.waitForExistence(timeout: 6)
        if !found { QA.shot(self, "search-empty-deck") }
        app.buttons["닫기"].firstMatch.tap()
        Ko.purge(app)
        XCTAssertTrue(found, "목록에 있는 빈 발표를 제목 그대로 검색했는데 '결과 없음' 이다")
    }

    /// 온보딩 연습으로 생긴 '예시 발표' 가 있을 때만: 장표 속 글자로 찾기.
    func testSearchFindsSlideByRecognizedText() throws {
        Ko.launch(app)
        try XCTSkipUnless(Ko.tile(app, "예시 발표").exists, "예시 발표가 없어 글자 검색을 볼 수 없다")
        app.searchFields.firstMatch.tap()
        app.typeText("매출")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "예시 발표")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6), "장표 속 글자(매출)로 검색했는데 예시 장표가 안 나온다")
        hit.tap()
        XCTAssertTrue(app.navigationBars["1 / 1"].waitForExistence(timeout: 6), "검색 결과를 눌렀는데 그 장표가 안 열린다")
    }

    /// 장표 한 장씩 든 발표 둘을 합치면 2장짜리 발표 하나가 되고, 다시 켠 뒤에도 그대로다.
    func testMergeTwoDecks_survivesRelaunch() {
        Ko.launch(app); Ko.purge(app)
        let a = uniq("MA"), b = uniq("MB")
        for n in [a, b] {
            XCTAssertTrue(Ko.createDeck(app, n))
            Ko.openDeck(app, n); Ko.capture(app, deck: n)
        }
        Ko.home(app)
        Ko.menu(app, "발표 합치기")
        XCTAssertTrue(app.navigationBars["0개 선택"].waitForExistence(timeout: 5), "합치기 고르기 화면이 안 열린다")
        Ko.tile(app, a).tap()
        Ko.tile(app, b).tap()
        let go = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "합치기")).firstMatch
        XCTAssertTrue(go.isEnabled, "두 발표를 골랐는데 합치기 단추가 꺼져 있다")
        go.tap(); sleep(2)
        // 확인을 물으면 합치기를 누른다
        for q in [app.alerts.buttons, app.sheets.buttons] {
            let c = q.matching(NSPredicate(format: "label BEGINSWITH %@", "합치기")).firstMatch
            if c.exists { c.tap(); sleep(2); break }
        }
        QA.dump(app, "merge-after")
        Ko.home(app)
        func state() -> (count: Int, label: String) {
            let left = [a, b].map { Ko.tile(app, $0) }.filter { $0.exists }
            return (left.count, left.first?.label ?? "")
        }
        var s = state()
        XCTAssertEqual(s.count, 1, "발표 둘을 합쳤는데 목록에 하나만 남지 않았다(\(s.count)개)")
        XCTAssertTrue(s.label.hasPrefix("2장"), "합친 발표가 2장이 아니다: \(s.label)")
        app = Ko.relaunch(app)
        s = state()
        XCTAssertEqual(s.count, 1, "다시 켠 뒤 합친 발표가 하나가 아니다(\(s.count)개)")
        XCTAssertTrue(s.label.hasPrefix("2장"), "다시 켠 뒤 합친 발표가 2장이 아니다: \(s.label)")
        Ko.purge(app)
    }

    func testViewMode_listSurvivesRelaunch() {
        Ko.launch(app)
        Ko.menu(app, "목록으로 보기")
        sleep(1)
        app = Ko.relaunch(app)
        app.navigationBars.buttons["더 보기"].firstMatch.tap()
        let list = app.buttons["목록으로 보기"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let kept = list.isSelected
        app.buttons["그리드로 보기"].tap() // 원래대로
        XCTAssertTrue(kept, "목록으로 보기로 바꿨는데 다시 켜니 그리드로 돌아갔다")
    }

    func testFreeLimit_tenDecks() throws {
        Ko.launch(app); Ko.purge(app)
        let tiles = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+장, .*"))
        let start = tiles.count
        try XCTSkipIf(start > 6, "이미 발표가 많아 개수를 믿을 수 없다(\(start)개)")
        var made = 0
        for i in 0..<12 {
            if Ko.createDeck(app, "QA-L\(i)") { made += 1 } else { break }
        }
        QA.shot(self, "limit")
        QA.dump(app, "limit")
        let blockedByPaywall = app.navigationBars["요금제"].exists
        Ko.home(app)
        Ko.purge(app)
        XCTAssertEqual(start + made, 10, "무료는 발표 10개까지라고 했는데 \(start)개 있던 상태에서 \(made)개를 더 만들 수 있었다")
        XCTAssertTrue(blockedByPaywall, "11번째 발표를 막을 때 요금제 화면이 뜨지 않았다")
    }
}
