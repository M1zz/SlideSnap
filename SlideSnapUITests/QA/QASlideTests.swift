import XCTest

/// 실제 카메라로 찍어 장표를 만들고, 그 장표로 하는 일들. (무엇이 찍히든 상관없는 것만 본다)
final class QASlideTests: QACase {
    private func deckWithSlides(_ n: Int, _ tag: String) -> String {
        Ko.launch(app); Ko.purge(app)
        let name = uniq(tag)
        XCTAssertTrue(Ko.createDeck(app, name), "빈 발표 만들기가 막혔다")
        Ko.openDeck(app, name)
        Ko.capture(app, deck: name, count: n)
        if !app.navigationBars[name].exists { Ko.openDeck(app, name) }
        return name
    }

    private func confirmDeleteIfAsked() {
        sleep(1)
        for q in [app.alerts.buttons, app.sheets.buttons, app.buttons] {
            let c = q.matching(NSPredicate(format: "label BEGINSWITH %@", "삭제")).firstMatch
            if c.exists && c.isHittable { c.tap(); break }
        }
        sleep(1)
    }

    func testCapture_memo_deleteSlide_surviveRelaunch() {
        let name = deckWithSlides(2, "P")
        XCTAssertTrue(Ko.slide(app, 2).waitForExistence(timeout: 5), "두 장 찍었는데 발표에 장표 2 가 없다")
        Ko.slide(app, 1).tap()
        XCTAssertTrue(app.navigationBars["1 / 2"].waitForExistence(timeout: 5), "장표를 눌렀는데 장표 화면이 안 열린다")
        let memo = "memo\(Int.random(in: 100...999))"
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "메모 칸이 없다")
        field.tap()
        app.typeText(memo) // 메모 칸은 여러 줄이라 return 은 줄바꿈이다. 누르지 않는다.
        sleep(1)
        XCTAssertEqual(field.value as? String, memo, "메모를 썼는데 칸에 남아 있지 않다")
        // 화면을 떠났다 돌아와도 남는가(앱을 끄기 전)
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(Ko.slide(app, 1).waitForExistence(timeout: 5))
        sleep(2)
        Ko.slide(app, 1).tap()
        let again = app.textFields.firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        XCTAssertEqual(again.value as? String, memo, "메모를 쓰고 발표로 나갔다 돌아오니 메모가 없다")
        sleep(2)

        app = Ko.relaunch(app)
        let tile = Ko.tile(app, name)
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "다시 켠 뒤 찍은 발표가 없다")
        XCTAssertTrue(tile.label.hasPrefix("2장"), "다시 켠 뒤 장 수가 2장이 아니다: \(tile.label)")
        Ko.openDeck(app, name)
        Ko.slide(app, 1).tap()
        let field2 = app.textFields.firstMatch
        XCTAssertTrue(field2.waitForExistence(timeout: 5))
        XCTAssertEqual(field2.value as? String, memo, "다시 켠 뒤 장표 메모가 남아 있지 않다")

        // 장표 하나 지우기 → 다시 켜도 한 장
        Ko.menu(app, "삭제")
        confirmDeleteIfAsked()
        app = Ko.relaunch(app)
        let tile2 = Ko.tile(app, name)
        XCTAssertTrue(tile2.waitForExistence(timeout: 5))
        XCTAssertTrue(tile2.label.hasPrefix("1장"), "장표 하나를 지웠는데 다시 켠 뒤 1장이 아니다: \(tile2.label)")
        Ko.purge(app)
    }

    /// 메모를 쓰고 화면을 떠나지 않은 채 앱이 꺼져도(강제 종료 · 죽음) 메모가 남는가.
    func testMemo_survivesKillWhileStillOnSlide() {
        let name = deckWithSlides(1, "M")
        Ko.slide(app, 1).tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "메모 칸이 없다")
        let memo = "kill\(Int.random(in: 100...999))"
        field.tap()
        app.typeText(memo)
        sleep(4)
        app = Ko.relaunch(app)
        Ko.openDeck(app, name)
        Ko.slide(app, 1).tap()
        let again = app.textFields.firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        let value = again.value as? String
        if value != memo { QA.shot(self, "memo-lost-after-kill") }
        Ko.purge(app)
        XCTAssertEqual(value, memo, "메모를 쓰고 4초 뒤 앱이 꺼졌는데, 다시 켜니 메모가 없다")
    }

    /// 메모를 쓰고 홈으로 나간 뒤(앱이 뒤로 감) 꺼지면 메모가 남는가 — 사람이 앱을 쓸어 끄는 흔한 길.
    func testMemo_survivesBackgroundThenKill() {
        let name = deckWithSlides(1, "B")
        Ko.slide(app, 1).tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "메모 칸이 없다")
        let memo = "bg\(Int.random(in: 100...999))"
        field.tap()
        app.typeText(memo)
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(4)
        app = Ko.relaunch(app)
        Ko.openDeck(app, name)
        Ko.slide(app, 1).tap()
        let again = app.textFields.firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        let value = again.value as? String
        if value != memo { QA.shot(self, "memo-lost-after-background") }
        Ko.purge(app)
        XCTAssertEqual(value, memo, "메모를 쓰고 홈으로 나간 뒤 앱이 꺼졌는데, 다시 켜니 메모가 없다")
    }

    func testStudy_knownAndAgain() {
        let name = deckWithSlides(2, "T")
        Ko.menu(app, "공부하기")
        let show = app.buttons["답 보기"]
        XCTAssertTrue(show.waitForExistence(timeout: 5), "공부하기 화면이 안 열린다")
        show.tap()
        XCTAssertTrue(app.buttons["다시 볼래요"].waitForExistence(timeout: 5), "답 보기 뒤 고르는 단추가 없다")
        app.buttons["다시 볼래요"].tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5), "두 번째 카드로 안 넘어간다")
        show.tap()
        app.buttons["알았어요"].tap()
        XCTAssertTrue(app.staticTexts["한 바퀴 끝났어요"].waitForExistence(timeout: 5), "두 장을 다 넘겼는데 끝 화면이 안 나온다")
        XCTAssertTrue(app.staticTexts["알았어요 1장 · 다시 볼래요 1장"].exists, "끝 화면 집계가 고른 것과 다르다")
        QA.dump(app, "study-end")
        // 헷갈린 장표만 다시 돌기
        let again = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label != %@", "다시", "처음부터 다시")).firstMatch
        XCTAssertTrue(again.exists, "헷갈린 장표만 다시 도는 단추가 없다")
        again.tap()
        XCTAssertTrue(app.staticTexts["1 / 1"].waitForExistence(timeout: 5), "다시 볼래요 한 장만 모아 돌지 않는다")
        app.buttons["닫기"].firstMatch.tap()
        _ = name
        Ko.purge(app)
    }

    func testExport_pdfAndImages_openShareSheet() {
        _ = deckWithSlides(1, "X")
        app.navigationBars.buttons["더 보기"].firstMatch.tap()
        let pdf = app.buttons["PDF로 내보내기"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 5), "메뉴에 PDF로 내보내기가 없다")
        pdf.tap(); sleep(1)
        QA.dump(app, "pdf-submenu")
        let one = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "한 장")).firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), "PDF 한 장씩 고르는 항목이 없다")
        one.tap()
        let sheet = app.otherElements["ActivityListView"]
        let ok = sheet.waitForExistence(timeout: 15)
        QA.dump(app, "pdf-share")
        XCTAssertTrue(ok, "PDF 한 장씩을 골랐는데 공유 창이 안 뜬다")
        let pdfNamed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "pdf")).firstMatch.exists
        XCTAssertTrue(pdfNamed, "공유 창에 PDF 문서가 안 보인다")
        closeShare()

        Ko.menu(app, "전체 이미지 공유")
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "전체 이미지 공유를 눌렀는데 공유 창이 안 뜬다")
        closeShare()
        Ko.purge(app)
    }

    private func closeShare() {
        let close = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", "닫기", "header.closeButton")).firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() } else { app.swipeDown() }
        sleep(2)
    }

    /// 잠긴(유료) 기능은 요금제 화면을 보여 주고, 닫으면 제자리로 돌아온다.
    func testLockedFeatures_showPaywall_andReturn() {
        let name = deckWithSlides(1, "K")
        let paywall = app.navigationBars["요금제"]
        for item in ["Markdown으로 내보내기 (Notion·Obsidian)", "PowerPoint로 내보내기", "Keynote로 내보내기"] {
            Ko.menu(app, item)
            XCTAssertTrue(paywall.waitForExistence(timeout: 6), "잠긴 '\(item)' 을 눌렀는데 요금제 화면이 안 뜬다")
            XCTAssertTrue(app.buttons["구독하기"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "구매")).firstMatch.exists, "요금제 화면에 사는 단추가 없다")
            paywall.buttons["닫기"].tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "요금제를 닫았는데 발표 화면으로 안 돌아온다")
        }
        // 장표 화면의 즐겨찾기(잠김)
        Ko.slide(app, 1).tap()
        let fav = app.navigationBars.buttons["즐겨찾기"]
        XCTAssertTrue(fav.waitForExistence(timeout: 5))
        fav.tap()
        let favPaywall = paywall.waitForExistence(timeout: 6)
        QA.shot(self, "favorite-tap")
        XCTAssertTrue(favPaywall, "잠긴 즐겨찾기를 눌렀는데 요금제 화면이 안 뜬다")
        paywall.buttons["닫기"].tap()
        // 촬영 화면의 녹음(잠김)
        Ko.home(app); Ko.openDeck(app, name)
        app.navigationBars[name].buttons["촬영하기"].tap()
        XCTAssertTrue(app.buttons["녹음 시작"].waitForExistence(timeout: 8))
        sleep(1)
        app.buttons["녹음 시작"].tap()
        XCTAssertTrue(paywall.waitForExistence(timeout: 6), "잠긴 녹음을 눌렀는데 요금제 화면이 안 뜬다")
        paywall.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["세워 두기"].waitForExistence(timeout: 5), "요금제를 닫았는데 촬영 화면으로 안 돌아온다")
        Ko.home(app)
        Ko.purge(app)
    }

    func testSlideTools_rotate_adjust_original() {
        let name = deckWithSlides(1, "O")
        Ko.slide(app, 1).tap()
        let img = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "장표 1")).firstMatch
        XCTAssertTrue(img.waitForExistence(timeout: 5), "장표 그림이 안 보인다")
        let before = img.frame
        Ko.menu(app, "오른쪽으로 돌리기")
        sleep(2)
        let after = img.frame
        XCTAssertNotEqual(before.width > before.height, after.width > after.height, "오른쪽으로 돌렸는데 장표의 가로세로가 그대로다 (\(before.size) → \(after.size))")
        // 원본 / 보정본
        app.buttons["원본"].tap()
        XCTAssertTrue(app.buttons["원본"].isSelected, "원본을 눌렀는데 선택되지 않는다")
        app.buttons["보정본"].tap()
        XCTAssertTrue(app.buttons["보정본"].isSelected)
        // 모서리 조정: 열리고, 돌아올 수 있다
        Ko.menu(app, "모서리 조정")
        sleep(2)
        QA.dump(app, "corner-adjust")
        QA.shot(self, "corner-adjust")
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["취소", "닫기", "완료"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "모서리 조정 화면에 돌아갈 단추가 없다")
        cancel.tap()
        XCTAssertTrue(app.navigationBars["1 / 1"].waitForExistence(timeout: 5), "모서리 조정을 닫았는데 장표 화면으로 안 돌아온다")
        // 돌린 것이 다시 켠 뒤에도 남는가
        app = Ko.relaunch(app)
        Ko.openDeck(app, name)
        Ko.slide(app, 1).tap()
        let img2 = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "장표 1")).firstMatch
        XCTAssertTrue(img2.waitForExistence(timeout: 5))
        XCTAssertEqual(img2.frame.width > img2.frame.height, after.width > after.height, "돌린 장표가 다시 켠 뒤 원래 방향으로 돌아갔다")
        Ko.purge(app)
    }
}
