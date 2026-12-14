import XCTest

/// 언어별로 주요 화면을 돌며 글을 모은다. 문구가 아니라 자리 · 종류 · 그림 이름으로 찾는다.
final class QALocaleTests: QACase {
    private var seen: [String: [String]] = [:]
    private var notes: [String] = []
    private var lang = "ko"

    func testLocale_ko() { walk("ko", "ko_KR") }
    func testLocale_enUS() { walk("en", "en_US") }

    private func collect(_ screen: String) {
        QA.shot(self, "loc-\(lang)-\(screen)")
        var labels: [String] = []
        for type in [XCUIElement.ElementType.staticText, .button, .switch, .textField, .searchField, .navigationBar] {
            for el in app.descendants(matching: type).allElementsBoundByIndex {
                let l = el.label
                if !l.isEmpty { labels.append(l) }
                if let p = el.placeholderValue, !p.isEmpty { labels.append(p) }
            }
        }
        seen[screen] = Array(Set(labels)).sorted()
        print("QALOC \(lang) \(screen) :: " + seen[screen]!.joined(separator: " ¦ "))
    }

    private func topBack() {
        let bars = app.navigationBars
        guard bars.count > 0 else { return }
        let first = bars.element(boundBy: bars.count - 1).buttons.element(boundBy: 0)
        if first.exists && first.isHittable { first.tap(); sleep(1) }
    }

    private func cameraIsOpen() -> Bool {
        app.otherElements.matching(NSPredicate(format: "value ENDSWITH %@", "×")).firstMatch.exists
    }

    private func closeCamera() {
        // 촬영 화면 왼쪽 위 단추(완료)
        for b in app.buttons.allElementsBoundByIndex where b.frame.minX < 60 && b.frame.minY < 130 && b.frame.minY > 60 && b.isHittable {
            b.tap(); sleep(2); return
        }
    }

    private func tapImage(_ id: String) -> Bool {
        let b = app.buttons.containing(.image, identifier: id).firstMatch
        if b.waitForExistence(timeout: 3) && b.isHittable { b.tap(); sleep(2); return true }
        let i = app.images[id].firstMatch
        if i.exists && i.isHittable { i.tap(); sleep(2); return true }
        let byId = app.buttons[id].firstMatch
        if byId.exists && byId.isHittable { byId.tap(); sleep(2); return true }
        return false
    }

    private func openMore() {
        let bar = app.navigationBars.firstMatch
        let more = bar.buttons.element(boundBy: bar.buttons.count - 1)
        more.tap(); sleep(1)
    }

    private func walk(_ l: String, _ locale: String) {
        // 준비(한국어로): 장표 한 장 든 발표
        Ko.launch(app); Ko.purge(app)
        let name = uniq("LOC")
        XCTAssertTrue(Ko.createDeck(app, name))
        Ko.openDeck(app, name); Ko.capture(app, deck: name)
        app.terminate()

        lang = l
        app = QA.app(lang: l, locale: locale)
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "\(l) 로 켜지지 않는다")
        sleep(4)
        if cameraIsOpen() { collect("camera"); closeCamera() } else { notes.append("촬영 화면이 저절로 열리지 않음") }
        // 발표 화면에 있으면 목록으로
        if app.buttons["BackButton"].exists { app.buttons["BackButton"].firstMatch.tap(); sleep(1) }
        collect("list")

        openMore(); collect("list-menu")
        if tapImage("gearshape") {
            collect("settings-1")
            // 설정의 하위 화면들
            for id in ["sparkles", "heart.fill", "gift.fill"] {
                if tapImage(id) { collect("settings-" + id); topBack() } else { notes.append("설정에서 \(id) 줄을 못 누름") }
            }
            app.swipeUp(); sleep(1)
            collect("settings-2")
            for id in ["lock.shield", "externaldrive.badge.timemachine", "square.2.layers.3d", "calendar"] {
                if tapImage(id) { collect("settings-" + id); topBack() } else { notes.append("설정에서 \(id) 줄을 못 누름") }
            }
            topBack() // 설정 닫기
        } else { notes.append("메뉴에서 설정을 못 누름") }

        // 발표 → 메뉴 → 이름 변경 창 → 공부하기 → 장표
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "\(l): 목록에 준비한 발표가 없다")
        tile.tap(); sleep(2)
        collect("deck")
        openMore(); collect("deck-menu")
        if tapImage("pencil") {
            collect("rename-alert")
            let cancel = app.alerts.buttons.element(boundBy: 0)
            if cancel.exists { cancel.tap(); sleep(1) }
        }
        openMore()
        if tapImage("graduationcap") {
            collect("study")
            // 공부 화면(시트)의 왼쪽 위 닫기 단추: 같은 자리에 깔린 '뒤로' 보다 뒤에 있는 것을 누른다
            let corner = app.buttons.allElementsBoundByIndex.filter { $0.frame.minX < 70 && $0.frame.minY < 130 && $0.frame.minY > 40 && $0.frame.width < 60 && $0.frame.height < 60 }
            corner.last?.tap(); sleep(2)
        }
        // 첫 장표 칸
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 79, dy: 174)).tap(); sleep(2)
        collect("slide")
        openMore(); collect("slide-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap(); sleep(1)

        // 판정
        var bad: [String] = []
        let keyLike = try! NSRegularExpression(pattern: "^[a-z][a-z0-9]*([._][a-z0-9_]+)+$")
        for (screen, labels) in seen {
            for s in labels {
                if s.contains(name) || s.contains("예시 발표") || s.contains("12월 14일 발표") { continue }
                if keyLike.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { bad.append("[\(screen)] 키가 그대로: \(s)") }
                if l != "ko", s.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
                    bad.append("[\(screen)] 한글: \(s)")
                }
            }
        }
        print("QALOC-NOTES \(l) :: " + notes.joined(separator: " / "))
        print("QALOC-BAD \(l) :: " + bad.joined(separator: " ¦ "))

        // 뒷정리(한국어로)
        app.terminate()
        app = QA.app(); Ko.launch(app); Ko.purge(app)
        XCTAssertTrue(bad.isEmpty, "\(l) 화면에 번역 안 된 글: \(bad.prefix(12).joined(separator: " ¦ "))")
        XCTAssertGreaterThanOrEqual(seen.count, 12, "\(l): 돌아본 화면이 모자라다(\(seen.keys.sorted())) \(notes)")
    }
}
