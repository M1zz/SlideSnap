import XCTest

/// QA 공용 도구. 화면을 바깥에서만 본다.
enum QA {
    static let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    static func app(lang: String = "ko", locale: String = "ko_KR", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(lang))", "-AppleLocale", locale] + extra
        return app
    }

    /// 시스템 권한 창이 뜨면 허용한다(카메라 · 마이크 · 알림 등).
    @discardableResult
    static func allowSystemAlerts(rounds: Int = 4) -> Int {
        var n = 0
        for _ in 0..<rounds {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1) else { break }
            let labels = ["허용", "Allow", "앱을 사용하는 동안 허용", "Allow While Using App", "확인", "OK", "계속", "Continue"]
            var tapped = false
            for l in labels where alert.buttons[l].exists {
                alert.buttons[l].tap(); tapped = true; n += 1; break
            }
            if !tapped {
                let b = alert.buttons.element(boundBy: max(0, alert.buttons.count - 1))
                if b.exists { b.tap(); n += 1 } else { break }
            }
        }
        return n
    }

    /// 좌표로 누른다(방해 요소 자동 처리에 걸리지 않게).
    static func poke(_ el: XCUIElement) {
        let f = el.frame
        springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
    }

    static func dump(_ app: XCUIApplication, _ tag: String) {
        print("QADUMP-BEGIN \(tag)")
        print(app.debugDescription)
        print("QADUMP-END \(tag)")
    }

    static func shot(_ test: XCTestCase, _ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        test.add(a)
    }
}

/// 한국어로 고정한 화면에서 쓰는 길잡이. 문구로 찾는 것은 여기에만 둔다.
enum Ko {
    static func launch(_ app: XCUIApplication) {
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 30)
        home(app)
    }

    static func relaunch(_ old: XCUIApplication) -> XCUIApplication {
        old.terminate()
        let app = QA.app()
        launch(app)
        return app
    }

    static func cameraOpen(_ app: XCUIApplication) -> Bool { app.buttons["세워 두기"].exists }
    static func atRoot(_ app: XCUIApplication) -> Bool {
        app.searchFields.firstMatch.exists && !app.buttons["BackButton"].exists && !cameraOpen(app)
            && !app.buttons["건너뛰기"].exists && !app.navigationBars["요금제"].exists && !app.navigationBars["설정"].exists
    }

    /// 어디에 있든 발표 목록(첫 화면)으로 돌아간다.
    static func home(_ app: XCUIApplication) {
        for i in 0..<10 {
            if i == 0 || QA.springboard.alerts.firstMatch.exists { QA.allowSystemAlerts(rounds: 1) }
            if app.buttons["건너뛰기"].exists { app.buttons["건너뛰기"].tap() }
            else if app.navigationBars["요금제"].buttons["닫기"].exists { app.navigationBars["요금제"].buttons["닫기"].tap() }
            else if app.navigationBars["설정"].buttons["닫기"].exists { app.navigationBars["설정"].buttons["닫기"].tap() }
            else if cameraOpen(app) { app.buttons["완료"].tap() }
            else if app.alerts.buttons["취소"].exists { app.alerts.buttons["취소"].tap() }
            else if app.buttons["BackButton"].exists { app.buttons["BackButton"].firstMatch.tap() }
            else if atRoot(app) { return }
            sleep(1)
        }
    }

    static func tile(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", \(name), ")).firstMatch
    }

    /// 발표 화면의 n번째 장표 칸(인식 못 한 장표는 이름 뒤에 안내가 붙는다).
    static func slide(_ app: XCUIApplication, _ n: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "장표 \(n)", "장표 \(n),")).firstMatch
    }

    static func menu(_ app: XCUIApplication, _ item: String, file: StaticString = #filePath, line: UInt = #line) {
        let more = app.navigationBars.buttons["더 보기"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "더 보기 단추가 없다", file: file, line: line)
        more.tap()
        let b = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", item, item + ",")).firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "메뉴에 '\(item)' 이 없다", file: file, line: line)
        b.tap()
    }

    /// 입력 창의 글 칸을 비우고 새로 쓴다. 칸을 먼저 눌러 키보드를 붙든 뒤 앱 전체에 친다
    /// (칸에 바로 치면 키보드가 내려가고, 그 뒤 단추 탭을 XCUITest 가 "방해 요소 처리"로 바꿔 취소를 눌러 버린다).
    static func clearAndType(_ app: XCUIApplication, _ field: XCUIElement, _ text: String) {
        field.tap()
        let old = (field.value as? String) ?? ""
        if !old.isEmpty && old != (field.placeholderValue ?? "") {
            app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2))
            usleep(600_000)
        }
        app.typeText(text)
        sleep(1)
    }

    /// 빈 발표를 만든다. 막히면(요금제 화면 등) false.
    @discardableResult
    static func createDeck(_ app: XCUIApplication, _ name: String) -> Bool {
        home(app)
        app.navigationBars.buttons["더 보기"].firstMatch.tap()
        let item = app.buttons["빈 발표 만들기"]
        guard item.waitForExistence(timeout: 5) else { return false }
        item.tap()
        let alert = app.alerts["새 발표"]
        guard alert.waitForExistence(timeout: 4) else { return false }
        clearAndType(app, app.textFields.firstMatch, name)
        let make = app.buttons["만들기"]
        guard make.isEnabled else { app.buttons["취소"].tap(); return false }
        make.tap()
        sleep(1)
        let stuck = alert.exists
        home(app)
        return !stuck
    }

    static func deleteDeck(_ app: XCUIApplication, _ name: String) {
        home(app)
        let t = tile(app, name)
        guard t.waitForExistence(timeout: 3) else { return }
        t.press(forDuration: 1.0)
        let del = app.buttons["삭제"]
        guard del.waitForExistence(timeout: 4) else { return }
        del.tap()
        sleep(1)
        // 확인 창이 뜨면 삭제를 한 번 더 누른다
        for q in [app.alerts.buttons, app.sheets.buttons, app.buttons] {
            let c = q.matching(NSPredicate(format: "label BEGINSWITH %@", "삭제")).firstMatch
            if c.exists && c.isHittable { c.tap(); break }
        }
        sleep(1)
    }

    /// QA 가 만든 발표(이름이 QA- 로 시작)를 모두 지운다.
    static func purge(_ app: XCUIApplication) {
        home(app)
        for _ in 0..<14 {
            let t = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", QA-")).firstMatch
            guard t.exists else { break }
            let label = t.label
            t.press(forDuration: 1.0)
            let del = app.buttons["삭제"]
            guard del.waitForExistence(timeout: 4) else { break }
            del.tap(); sleep(1)
            for q in [app.alerts.buttons, app.sheets.buttons, app.buttons] {
                let c = q.matching(NSPredicate(format: "label BEGINSWITH %@", "삭제")).firstMatch
                if c.exists && c.isHittable { c.tap(); break }
            }
            sleep(1)
            if app.buttons[label].exists { break } // 안 지워지면 돌지 않는다
        }
    }

    static func openDeck(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        home(app)
        let t = tile(app, name)
        XCTAssertTrue(t.waitForExistence(timeout: 5), "목록에 '\(name)' 발표가 없다", file: file, line: line)
        t.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "'\(name)' 발표 화면이 안 열린다", file: file, line: line)
    }

    /// 열려 있는 발표 안에서 실제 카메라로 n장 찍는다(무엇이 찍히든 상관없다).
    static func capture(_ app: XCUIApplication, deck: String, count: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars[deck].buttons["촬영하기"].tap()
        sleep(2)
        QA.allowSystemAlerts(rounds: 2)
        XCTAssertTrue(app.buttons["세워 두기"].waitForExistence(timeout: 8), "촬영 화면이 안 열린다", file: file, line: line)
        sleep(2)
        let seen = app.buttons["촬영한 장표 보기"]
        for i in 1...count {
            let shutters = app.buttons.matching(identifier: "촬영하기").allElementsBoundByIndex
            let shutter = shutters.last { $0.frame.minY > 600 } ?? shutters.last!
            shutter.tap()
            let ok = NSPredicate(format: "value BEGINSWITH %@", "\(i)장")
            let e = XCTNSPredicateExpectation(predicate: ok, object: seen)
            XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: 10), .completed, "셔터를 눌렀는데 \(i)번째 장이 담기지 않는다(표시: \(String(describing: seen.value)))", file: file, line: line)
            sleep(1)
        }
        app.buttons["완료"].tap()
        sleep(2)
        if app.navigationBars["요금제"].buttons["닫기"].waitForExistence(timeout: 3) { app.navigationBars["요금제"].buttons["닫기"].tap(); sleep(1) }
    }
}

/// 실패하면 화면 계층과 스크린샷을 남기는 바탕 클래스.
class QACase: XCTestCase {
    var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = QA.app()

    }
    override func tearDown() {
        if let run = testRun, run.failureCount > 0, app != nil {
            QA.shot(self, "FAIL-\(name)")
            QA.dump(app, "FAIL-\(name)")
        }
    }
    func uniq(_ p: String) -> String { "QA-\(p)\(Int(Date().timeIntervalSince1970) % 100000)" }
}
