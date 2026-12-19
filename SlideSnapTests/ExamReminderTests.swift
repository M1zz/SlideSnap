import XCTest
@testable import SlideSnap

/// 시험 알림은 시험 전날 저녁 8시에 울린다 (시험이 몇 시든).
final class ExamReminderTests: XCTestCase {
    func testFiresTheEveningBeforeTheExam() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let exam = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        XCTAssertEqual(ExamReminder.fireDate(forExam: exam, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 20)))
    }
}
