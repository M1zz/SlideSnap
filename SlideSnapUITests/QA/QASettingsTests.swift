import XCTest

/// 설정이 남는지, 설정 안의 단추가 다 어딘가로 가고 돌아오는지.
final class QASettingsTests: QACase {
    private func openSettings() {
        Ko.home(app)
        Ko.menu(app, "설정")
        XCTAssertTrue(app.navigationBars["설정"].waitForExistence(timeout: 5), "설정이 안 열린다")
    }

    private func launchRow() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "앱을 열면")).firstMatch
    }

    func testOpenBehaviorSetting_survivesRelaunch_andIsHonored() {
        Ko.launch(app)
        openSettings()
        let row = launchRow()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "'앱을 열면' 설정이 없다")
        let original = row.label
        let before = Set(app.buttons.allElementsBoundByIndex.map(\.label))
        row.tap(); sleep(1)
        QA.dump(app, "open-behavior-menu")
        let options = app.buttons.allElementsBoundByIndex.filter { !before.contains($0.label) && $0.isHittable }
        guard let other = options.first(where: { !$0.isSelected }) else { return XCTFail("'앱을 열면' 을 눌렀는데 고를 것이 없다") }
        let picked = other.label
        other.tap(); sleep(1)
        XCTAssertNotEqual(launchRow().label, original, "다른 값을 골랐는데 설정 줄이 그대로다")
        let changed = launchRow().label

        // 다시 켜면: 카메라가 저절로 열리지 않아야 하고, 설정 값도 그대로
        app.terminate()
        app = QA.app(); app.launch(); sleep(5)
        let cameraOpened = Ko.cameraOpen(app)
        Ko.home(app)
        openSettings()
        let kept = launchRow().label
        // 원래대로 돌려놓는다
        launchRow().tap(); sleep(1)
        let back = app.buttons.allElementsBoundByIndex.filter { !before.contains($0.label) && $0.isHittable && $0.label != picked }.first
        back?.tap(); sleep(1)
        XCTAssertEqual(kept, changed, "바꾼 '앱을 열면' 설정이 다시 켠 뒤 원래대로 돌아갔다")
        XCTAssertFalse(cameraOpened, "'\(picked)' 로 바꿨는데 다시 켜니 여전히 카메라가 바로 열린다")
    }

    /// 설정의 줄마다: 누르면 화면이 바뀌고, 닫거나 뒤로 가면 설정으로 돌아온다.
    func testSettingsRows_openAndReturn() {
        Ko.launch(app)
        openSettings()
        var problems: [String] = []
        let rows = ["장표스냅 Plus · Pro", "개발자 응원하기", "선물하기", "내 데이터는 어디에", "백업 및 복원", "피드백 보내기", "Siri와 단축어", "앞으로 만들 기능"]
        for r in rows {
            let b = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", r, r + ",")).firstMatch
            var tries = 0
            while !(b.exists && b.isHittable) && tries < 4 { app.swipeUp(); tries += 1 }
            guard b.exists && b.isHittable else { problems.append("\(r): 줄을 못 찾음"); continue }
            let sig = signature()
            b.tap(); sleep(2)
            if signature() == sig { problems.append("\(r): 눌러도 화면이 그대로"); continue }
            QA.shot(self, "settings-\(r)")
            // 돌아오기: 맨 위 내비게이션 막대의 첫 단추
            var returned = inSettings()
            for _ in 0..<3 where !returned {
                let bars = app.navigationBars
                let first = bars.element(boundBy: bars.count - 1).buttons.element(boundBy: 0)
                if first.exists && first.isHittable { first.tap() } else { app.swipeDown() }
                sleep(1)
                returned = inSettings()
            }
            if !returned { problems.append("\(r): 돌아갈 길이 없다"); QA.shot(self, "deadend-\(r)"); Ko.home(app); openSettings() }
        }
        XCTAssertTrue(problems.isEmpty, "설정 줄 문제: \(problems.joined(separator: " / "))")
    }

    /// 맨 위에 떠 있는 화면이 설정인가(위에 다른 화면이 덮여 있으면 아니다).
    private func inSettings() -> Bool {
        let bars = app.navigationBars
        guard bars.count > 0, bars.element(boundBy: bars.count - 1).identifier == "설정" else { return false }
        let close = app.navigationBars["설정"].buttons["닫기"]
        return close.exists && close.isHittable
    }

    private func signature() -> String {
        app.navigationBars.allElementsBoundByIndex.map(\.identifier).joined(separator: "|") + "#" + String(app.staticTexts.count)
    }
}
