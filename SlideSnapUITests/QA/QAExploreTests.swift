import XCTest

/// 화면을 살피는 용도(판정에 넣지 않는다). 환경 변수 QA_STEPS 의 단계를 차례로 한다.
/// 단계: launch | relaunch | alerts | dump:tag | shot:name | sleep:n | tap:이름 | tapi:종류:번호 | type:글 | back
///       | tapxy:0.5,0.5 | swipe:up/down/left/right | press:이름 (길게) | lang:en,en_US
final class QAExploreTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    func testScripted() {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["QA_STEPS"], !raw.isEmpty else { return }
        var lang = "ko", locale = "ko_KR"
        var app = QA.app()
        for step in raw.components(separatedBy: ";;") {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let cmd = parts[0], arg = parts.count > 1 ? parts[1] : ""
            switch cmd {
            case "lang":
                let p = arg.components(separatedBy: ","); lang = p[0]; locale = p[1]
            case "launch":
                app = QA.app(lang: lang, locale: locale); app.launch(); sleep(3)
            case "relaunch":
                app.terminate(); app = QA.app(lang: lang, locale: locale); app.launch(); sleep(3)
            case "alerts": QA.allowSystemAlerts()
            case "dump": QA.dump(app, arg)
            case "shot": QA.shot(self, arg)
            case "sleep": sleep(UInt32(arg) ?? 1)
            case "tap":
                let el = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", arg, arg))
                    .matching(NSPredicate(format: "elementType IN %@", [XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.switch.rawValue, XCUIElement.ElementType.searchField.rawValue, XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.image.rawValue, XCUIElement.ElementType.other.rawValue, XCUIElement.ElementType.menuItem.rawValue])).firstMatch
                if el.waitForExistence(timeout: 5) { el.tap(); sleep(1) } else { print("QASTEP-MISS tap \(arg)") }
            case "tapc":
                let el = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", arg)).firstMatch
                if el.waitForExistence(timeout: 5) { el.tap(); sleep(1) } else { print("QASTEP-MISS tapc \(arg)") }
            case "tapl":
                // 같은 이름이 여럿일 때 맨 뒤(맨 위에 뜬) 것을 누른다
                let q = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", arg, arg))
                if q.firstMatch.waitForExistence(timeout: 5) { q.element(boundBy: q.count - 1).tap(); sleep(1) } else { print("QASTEP-MISS tapl \(arg)") }
            case "clear":
                let f = app.textFields.firstMatch
                if f.exists, let v = f.value as? String { f.tap(); app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: v.count + 2)) }
            case "press":
                let el = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", arg, arg)).firstMatch
                if el.waitForExistence(timeout: 5) { el.press(forDuration: 1.2); sleep(1) } else { print("QASTEP-MISS press \(arg)") }
            case "tapi":
                let p = arg.components(separatedBy: ":")
                let q: XCUIElementQuery
                switch p[0] {
                case "cell": q = app.cells
                case "button": q = app.buttons
                case "image": q = app.images
                case "text": q = app.staticTexts
                case "field": q = app.textFields
                default: q = app.otherElements
                }
                let el = q.element(boundBy: Int(p[1]) ?? 0)
                if el.waitForExistence(timeout: 5) { el.tap(); sleep(1) } else { print("QASTEP-MISS tapi \(arg)") }
            case "tapxy":
                let p = arg.components(separatedBy: ",").compactMap { Double($0) }
                app.coordinate(withNormalizedOffset: CGVector(dx: p[0], dy: p[1])).tap(); sleep(1)
            case "type": app.typeText(arg.replacingOccurrences(of: "\\n", with: "\n")); sleep(1)
            case "swipe":
                switch arg { case "up": app.swipeUp(); case "down": app.swipeDown(); case "left": app.swipeLeft(); default: app.swipeRight() }
                sleep(1)
            case "back":
                let b = app.navigationBars.buttons.element(boundBy: 0)
                if b.exists { b.tap(); sleep(1) }
            default: print("QASTEP-UNKNOWN \(step)")
            }
        }
    }
}
