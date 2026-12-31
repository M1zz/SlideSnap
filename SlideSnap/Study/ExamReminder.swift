import SwiftUI
import UserNotifications
import SlideSnapModels

/// 시험 전날 저녁, 그 강의에서 찍은 장표를 복습하라고 다시 부르는 알림 — 기기 안에서만 예약한다(서버 없음). 무료 기능이라 요금제 게이트가 없다.
/// 발표마다 시험 날짜를 고르면 켜진다(따로 켜는 스위치가 없다). 날짜는 이 기기에만 둔다(UserDefaults).
/// 발표가 바뀌거나 앱이 뒤로 갈 때 다시 예약한다. 누르면 그 발표의 다시 볼 장표(없으면 첫 장)를 연다.
enum ExamReminder {
    private static let key = "exam.dates"
    private static let idPrefix = "comeback.exam."
    /// 전날 몇 시에 울리는가.
    static let hour = 20
    /// 한꺼번에 걸어 두는 시험 수(64개 한도 안).
    static let limit = 60

    /// 발표 id → 시험 날짜.
    static var dates: [UUID: Date] {
        get {
            let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, Date(timeIntervalSince1970: v)) } })
        }
        set {
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.uuidString, $1.timeIntervalSince1970) }),
                                      forKey: key)
        }
    }

    /// 시험 전날 저녁 8시.
    static func fireDate(forExam exam: Date, calendar: Calendar = .current) -> Date? {
        guard let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: exam)) else { return nil }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayBefore)
    }

    /// 지금 발표들로 시험 알림을 다시 건다. 지난 시험 · 지운 발표의 날짜는 버린다.
    @MainActor static func refresh(_ presentations: [Presentation], now: Date = .now) {
        let byID = Dictionary(uniqueKeysWithValues: presentations.map { ($0.id, $0) })
        let kept = dates.filter { byID[$0.key] != nil && $0.value >= Calendar.current.startOfDay(for: now) }
        if kept.count != dates.count { dates = kept }

        let center = UNUserNotificationCenter.current()
        Task {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            let upcoming = kept.compactMap { id, exam in fireDate(forExam: exam).map { (id, $0) } }
                .filter { $0.1 > now }
                .sorted { $0.1 < $1.1 }
                .prefix(limit)
            for (id, fire) in upcoming {
                guard let p = byID[id], !p.slides.isEmpty else { continue }
                let review = p.slides.first { $0.studyMark == .review } ?? p.slides[0]
                let content = UNMutableNotificationContent()
                content.title = String(localized: "내일이 시험이에요")
                content.body = String(localized: "「\(p.title)」에서 찍은 장표를 한 번 더 훑어봐요.")
                content.sound = .default
                content.userInfo = ["presentation": id.uuidString, "slide": review.id.uuidString]
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                try? await center.add(UNNotificationRequest(
                    identifier: idPrefix + id.uuidString, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
    }
}

/// 알림을 누르면 그 장표를 연다. 앱이 앞에 있어도 배너를 보인다.
final class ExamReminderDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = ExamReminderDelegate()

    /// `@MainActor` 가 없으면 끝났다는 답이 메인 밖에서 나가 UIKit 이 앱을 멈춘다(알림을 누르면 꺼짐).
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let p = (info["presentation"] as? String).flatMap(UUID.init(uuidString:)),
              let s = (info["slide"] as? String).flatMap(UUID.init(uuidString:)) else { return }
        await MainActor.run { AppRouter.shared.slideRequest = SlideRoute(presentationID: p, slideID: s) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// 발표의 더 보기 ▸ 시험 날짜. 날짜를 고르고 저장하면 그 전날 저녁에 알림이 간다.
/// 처음 저장할 때 권한을 묻고, 막혀 있으면 설정 앱으로 가는 한 줄을 보인다.
struct ExamDateSheet: View {
    let presentationID: UUID
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var hasDate = false
    @State private var denied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("시험 날짜", selection: $date,
                               in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                } footer: {
                    Text("시험 전날 저녁 8시에 이 발표의 장표를 복습하라고 알려 드려요.")
                }
                if denied {
                    Button("알림이 꺼져 있어요. 설정에서 켜 주세요.") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.body)
                }
                if hasDate {
                    Button("시험 날짜 지우기", role: .destructive) {
                        ExamReminder.dates[presentationID] = nil
                        ExamReminder.refresh(store.presentations)
                        dismiss()
                    }
                }
            }
            .navigationTitle("시험 날짜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", systemImage: "checkmark") { Task { await save() } }
                }
            }
            .onAppear {
                if let saved = ExamReminder.dates[presentationID] {
                    date = saved
                    hasDate = true
                }
            }
        }
    }

    private func save() async {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { denied = true; return }
        ExamReminder.dates[presentationID] = date
        ExamReminder.refresh(store.presentations)
        dismiss()
    }
}
